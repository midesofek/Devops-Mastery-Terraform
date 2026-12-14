# 01 – Reading Terraform plans

Three small changes against a free setup (VPC, subnet, route table, association) to see what each plan symbol actually means.

![graph](./docs/graph.png)

## 1. Update in place (`~`)

Changed a tag on the VPC.

```
~ resource "aws_vpc" "my_vpc" {
      id   = "vpc-0013b42805c79b965"
    ~ tags = {
        + "Environment" = "lab"
        ~ "Name"        = "MyVPC" -> "MyVPC-reading-plans"
      }
```

Same ID before and after, so nothing was rebuilt. Full plan: [01-update.txt](./01-update.txt)

## 2. Replace (`-/+`)

Changed the subnet CIDR from `10.0.0.0/24` to `10.0.1.0/24`.

```
~ cidr_block = "10.0.0.0/24" -> "10.0.1.0/24" # forces replacement   (subnet)
~ subnet_id  = "subnet-0c86..." -> (known after apply) # forces replacement   (association)
```

- I only changed the subnet. The association got replaced too, because the subnet ID it points to changed.
- Apply order: association destroyed → subnet destroyed → subnet created → association created. Destroy goes in reverse dependency order, create goes forward.
- `availability_zone` showed `(known after apply)`. I hadn't pinned it, and the new subnet moved from `us-east-1a` to `us-east-1b`. Pin the AZ if it matters.

Full plan: [02-replace.txt](./02-replace.txt)

## 3. Destroy (`-`)

Deleted the association block from the code.

```
# aws_route_table_association.subnet_1_assoc will be destroyed
# (because aws_route_table_association.subnet_1_assoc is not in configuration)
```

Full plan: [03-destroy.txt](./03-destroy.txt)

## What I check before typing "yes"

- The summary line matches what I expected to change
- Any `-` or `-/+` I didn't expect
- `# forces replacement` and what it pulls along with it
- `(known after apply)` on things that matter (AZ, IPs, IDs)

Each plan was saved with `plan -out` and applied from the file, so what I reviewed is what ran.
