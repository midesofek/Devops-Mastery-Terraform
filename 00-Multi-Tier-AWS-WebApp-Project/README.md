# Multi-Tier Web App on AWS with Terraform

> Day 0 of my Terraform Associate (004) roadmap: a highly available, auto-scaling web tier in a custom VPC, built from a written brief and deployed with Terraform.

![Architecture](./docs/architecture.png)

**Status:** ✅ Complete: Deployed, verified, destroyed · **Tag:** `v0.1` · **Terraform:** `v1.12.2` · **AWS provider:** `v6.75.0`

---

## What this builds

| Layer          | Resources                                                                                                                                       |
| -------------- | ----------------------------------------------------------------------------------------------------------------------------------------------- |
| Network        | Custom VPC `10.0.0.0/16` with DNS hostnames on, 2 public + 2 private subnets in `us-east-1a` / `us-east-1b`, Internet Gateway                   |
| Egress         | 2 Elastic IPs, 2 NAT Gateways (one per AZ), 3 route tables + 4 associations                                                                     |
| Security       | `ALBSG` (HTTP from the internet), `WebSG` (HTTP **only from ALBSG**, no SSH)                                                                    |
| Access         | IAM role `EC2_SSM` + `AmazonSSMManagedInstanceCore` + instance profile `LT_Profile` (Session Manager, no SSH keys)                              |
| Load balancing | Internet-facing ALB `WebALB`, listener on :80, target group `WebTG` with a `/` health check                                                     |
| Compute        | Launch template (Amazon Linux 2023, `t3.micro`, Apache via user data) + Auto Scaling group `ASG` (min 1 / desired 2 / max 4, ELB health checks) |

**31 resources + 2 data sources.** Request path: `Browser → WebALB (public subnets) → Listener :80 → WebTG → EC2 (private subnets)`.

---

## Repo layout

```
00-Multi-Tier-AWS-WebApp-Project/
├── main.tf            # all resources, grouped by task
├── variables.tf       # declarations only
├── terraform.tfvars   # values (nothing secret in here)
├── outputs.tf         # ALB DNS name + instance IDs
├── userdata.sh        # Apache install script
└── .terraform.lock.hcl
```

## How to run

```bash
terraform init
terraform fmt -check && terraform validate
terraform plan -out=tfplan        # review it: expect 31 to add
terraform apply tfplan            # ~5–7 min (NAT gateways and the ALB are the slow ones)
terraform output                  # ALB DNS name + instance IDs
terraform destroy                 # always, when done
```

**Prerequisites:** an AWS account, Terraform `1.x` or later, and credentials for an IAM user with `AdministratorAccess` (personal lab account) (see [incident #1](#what-broke-and-how-i-fixed-it)).

---

## Verification

| #   | Check                                                                         | Result                               |
| --- | ----------------------------------------------------------------------------- | ------------------------------------ |
| 1   | VPC resource map: public subnets → `Public_RT` → IGW                          | ![](./docs/resource-map-public.png)  |
| 2   | VPC resource map: each private subnet → its own private RT → its own NAT GW   | ![](./docs/resource-map-private.png) |
| 3   | ALB DNS name: _"This is an app server in AWS Region US-EAST-1"_               | ![](./docs/alb-dns-name.png)         |
| 4   | ALB active, internet-facing, in 2 AZs, listener HTTP:80 forwarding to WebTG   | ![](./docs/alb-active-in-2azs.png)   |
| 5   | `terraform graph`: NAT gateways → IGW edge (proves the explicit `depends_on`) | ![](./docs/terraform-graph.svg)      |

---

## Brief vs what I built

The brief was the starting point, not the spec. Every deviation below is deliberate.

| Brief says                                                     | I built                                                                    | Why                                                                                                                                                                                                                                                 |
| -------------------------------------------------------------- | -------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Static values allowed in places                                | Every value in `variables.tf` + `terraform.tfvars`; AMI from a data source | Brief's own guideline; AZs as variables so a region change doesn't break the subnets                                                                                                                                                                |
| `WebSG` allows SSH + HTTP                                      | HTTP only, **from `ALBSG` only** (`referenced_security_group_id`)          | Instances are reached through SSM, so port 22 has no purpose. Only the ALB can reach the web tier: least privilege                                                                                                                                  |
| Policy `AmazonEC2RoleforSSM`                                   | `AmazonSSMManagedInstanceCore`                                             | [AWS](https://docs.aws.amazon.com/aws-managed-policy/latest/reference/AmazonEC2RoleforSSM.html) marks AmazonEC2RoleforSSM as deprecated and recommends AmazonSSMManagedInstanceCore, which gives the SSM agent only what it needs: least privilege. |
| "2 EC2 instances (Instance A and B)" + an ASG with desired = 2 | ASG only                                                                   | Standalone instances plus the ASG would mean **4** servers, 2 of them unmanaged                                                                                                                                                                     |
| Creates ALB and target group                                   | Also added an `aws_lb_listener`                                            | The brief never mentions it; without a listener the ALB forwards nothing                                                                                                                                                                            |
| User data `#!bin/bash`                                         | `#!/bin/bash`, passed through `base64encode(file(...))`                    | Missing `/` → the script never runs. Launch templates require base64 user data                                                                                                                                                                      |
| `t2.micro`                                                     | `t3.micro`                                                                 | t2.micro needs a paid plan on my account; t3.micro is free-plan eligible.                                                                                                                                                                           |
| "Launch template in the private subnets"                       | Subnets set on the **ASG** (`vpc_zone_identifier`)                         | A launch template describes _what_ to launch; the ASG decides _where_ and _how many_                                                                                                                                                                |
| Verify with `curl http://<instance public IP>`                 | Verified via the ALB DNS name + `curl localhost` inside SSM                | Private-subnet instances have no public IP; that step can't work                                                                                                                                                                                    |

---

## Answers to the brief's "things to think about"

**Do you need one or more route tables? Why?**
Three. Public_RT sends both public subnets to the IGW. Each private subnet gets its own route table pointing to the NAT gateway in the same AZ, so losing one AZ doesn't cut off the other's outbound traffic.

**How do private-subnet instances reach the internet and AWS services?**
Outbound only. Each private route table sends 0.0.0.0/0 to the NAT gateway in the same AZ, which forwards it out through the IGW. No inbound connections are possible, which is how yum and the SSM agent work without public IPs

**Can the web tier live in private subnets 1 and 2?**
Yes. Users only talk to the ALB in the public subnets, and the ALB forwards to the servers privately. The servers reach out through the NAT gateways for updates, but nothing on the internet can reach them directly, which is safer.

---

## Dependencies Terraform can't see

Terraform builds its graph from references. Two orderings had no reference, so I declared them:

1. **NAT gateways → Internet Gateway.** A NAT gateway references its subnet and EIP, but nothing ties it to the IGW, which it needs in order to work. AWS provider docs recommend this `depends_on`.
2. **ASG → private route table associations.** On a fresh apply, the subnets exist within seconds but the NAT gateways take ~2 min. Without this, instances boot with no route out, `yum install httpd` fails, health checks fail, and the ASG cycles instances until the NATs are ready. **Terraform can't know that a script _inside_ the instance needs the internet at boot.** Only I do.

Apply log proof: `aws_autoscaling_group.asg: Creating...` only starts after `private_rt_assoc1` completes.

```zsh
aws_subnet.private_subnet1: Creation complete after 2s [id=subnet-0e209d0bc2e31cc3b]
...
aws_nat_gateway.nat_gw1: Creation complete after 1m59s [id=nat-05de1b8786b14fd4a]
aws_route_table.private_rt1: Creating...
aws_route_table.private_rt1: Creation complete after 3s [id=rtb-0903ec24de2a54aa4]
aws_route_table_association.private_rt_assoc1: Creating...
aws_route_table_association.private_rt_assoc1: Creation complete after 1s [id=rtbassoc-0f7d92df939479e85]
aws_autoscaling_group.asg: Creating...
```

---

## What broke and how I fixed it

### Incident #1: partial apply from missing IAM permissions

- **Symptom:** apply created 6 security-group resources, then failed: `ec2:DescribeAddressesAttribute` denied on both EIPs and `iam:CreateRole` denied.
- **Cause:** the `terraform-admin` IAM user only had `AmazonVPCFullAccess` permissions.
- **What Terraform did:** no rollback. The EIPs existed in AWS but couldn't be read back, so they were recorded in state as **tainted**.
- **Fix:** granted `AdministratorAccess` (for personal lab), ran `terraform state list` to see what existed, re-planned (`11 to add, 2 to destroy`: the tainted EIPs were replaced), and applied cleanly.

### Plan passed, but it was still wrong

Mistakes `plan` accepted, or that would only have surfaced at apply:

| Mistake                                                    | Symptom / risk                                                              | Fix                                                                                           |
| ---------------------------------------------------------- | --------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------- |
| `enable_dns_hostnames = false`                             | Didn't meet the brief                                                       | `true`                                                                                        |
| `route = []` on `Public_RT`                                | Explicitly _zero_ routes; Terraform would also delete any route added later | A `route` block `0.0.0.0/0 → IGW`                                                             |
| No route table associations (Task 1, then again in Task 2) | "Public" subnets weren't public; private subnets had no NAT egress          | `aws_route_table_association` ×4. **A route table does nothing until a subnet is associated** |
| `ALBSG` ingress from the VPC CIDR                          | Browser test would time out                                                 | `0.0.0.0/0`                                                                                   |
| `"traﬃc"`, a ligature character pasted from the PDF        | Plan fine; AWS rejects non-ASCII SG descriptions at apply                   | Retyped it                                                                                    |
| `security_groups = [aws_security_group.albsg.arn]`         | Wrong attribute (ARN instead of ID)                                         | `.id`                                                                                         |
| AMI filter `...-x86_64-gp2`                                | That's Amazon Linux **2** naming; it would return no results                | `al2023-ami-2023.*-x86_64`                                                                    |

### Errors plan caught

| Error                              | Cause                                      | Fix                                    |
| ---------------------------------- | ------------------------------------------ | -------------------------------------- |
| `element 0: string required`       | Passed the whole SG object (14 attributes) | Pick an attribute: `.id`               |
| `Reference to undeclared resource` | `aws_ami.al2023`                           | Data sources are `data.aws_ami.al2023` |
| `Invalid reference`                | `name = ASG` (no quotes = a reference)     | `"ASG"`                                |

### Rule of thumb I took from this

| Argument                                                         | Wants                |
| ---------------------------------------------------------------- | -------------------- |
| `security_groups`, `subnets`, `vpc_id`, `vpc_security_group_ids` | `.id` (EC2/VPC APIs) |
| `load_balancer_arn`, `target_group_arn(s)`                       | `.arn` (ELB APIs)    |

---

## Workflow habits used

- Provider pinned with `~> 6.0`; `.terraform.lock.hcl` committed
- `terraform fmt` before every commit
- `plan -out=tfplan` → `apply tfplan`, so what I reviewed is exactly what ran (`tfplan` is gitignored)
- Refactored hard-coded values into variables and proved it with **"No changes. Your infrastructure matches the configuration."**
- Expensive pieces (NAT, EIP, ALB, EC2) applied only once their config was complete; destroyed at the end of every session

---

## Terraform Associate (004) objectives this project proves

| Objective                                             | Where                                                                                                                        |
| ----------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------- |
| 2a, 2b: providers, versioning                         | `required_providers`, lock file                                                                                              |
| 2d: state                                             | Incident #1 (partial apply, tainted resources)                                                                               |
| 3a–3g: init / validate / plan / apply / destroy / fmt | [How to run](#how-to-run), saved plans                                                                                       |
| 4a: `resource` vs `data` blocks                       | `data "aws_ami"`, `data "aws_instances"`                                                                                     |
| 4b: cross-resource references                         | WebSG ingress references ALBSG's ID, the launch template uses LT_Profile and WebSG, and the listener forwards to WebTG's ARN |
| 4c: variables and outputs                             | `variables.tf`, `terraform.tfvars`, `outputs.tf`                                                                             |
| 4f: resource dependencies                             | [Dependencies Terraform can't see](#dependencies-terraform-cant-see)                                                         |
| 7b: inspect state with the CLI                        | `terraform state list` during Incident #1                                                                                    |

## What I'd improve next

- [ ] `count` / `for_each` instead of copy-pasted subnet pairs → **v0.4 / v0.5**
- [ ] AZs from `data "aws_availability_zones"` → **v0.2**
- [ ] Remote state in S3 with locking → **Day 4**
- [ ] `ignore_changes = [desired_capacity]` + `create_before_destroy` on `WebSG` → **Day 7**
- [ ] Split into `network` / `compute` / `iam` modules → **v1.0**
- [ ] HTTPS listener with ACM; target tracking scaling policy

---

Part of [Devops-Mastery-Terraform](https://github.com/midesofek/Devops-Mastery-Terraform)
