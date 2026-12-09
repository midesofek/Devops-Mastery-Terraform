terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

provider "aws" {
  region = var.region
}


resource "aws_vpc" "custom_vpc" {
  cidr_block           = var.vpc_cidr_block
  enable_dns_hostnames = true

  tags = {
    Name = "custom_VPC"
  }
}


# Create an Internet Gateway
resource "aws_internet_gateway" "igw" {
  vpc_id = aws_vpc.custom_vpc.id

  tags = {
    Name = "IGW-custom_VPC"
  }
}

# Create 2 public subnets
resource "aws_subnet" "public_subnet1" {
  vpc_id                  = aws_vpc.custom_vpc.id
  cidr_block              = var.pub_subnet1_cidr
  availability_zone       = var.az1
  map_public_ip_on_launch = true

  tags = {
    Name = "Public_Subnet1"
  }
}

resource "aws_subnet" "public_subnet2" {
  vpc_id                  = aws_vpc.custom_vpc.id
  cidr_block              = var.pub_subnet2_cidr
  availability_zone       = var.az2
  map_public_ip_on_launch = true

  tags = {
    Name = "Public_Subnet2"
  }
}

# Create a route table
resource "aws_route_table" "public_rt" {
  vpc_id = aws_vpc.custom_vpc.id

  route {
    cidr_block = var.default_route_cidr
    gateway_id = aws_internet_gateway.igw.id
  }

  tags = {
    Name = "Public_RT"
  }
}

# Associate the route table with the public subnets
resource "aws_route_table_association" "public_rt_assoc1" {
  subnet_id      = aws_subnet.public_subnet1.id
  route_table_id = aws_route_table.public_rt.id
}

resource "aws_route_table_association" "public_rt_assoc2" {
  subnet_id      = aws_subnet.public_subnet2.id
  route_table_id = aws_route_table.public_rt.id
}

# Create 2 private subnets
resource "aws_subnet" "private_subnet1" {
  vpc_id            = aws_vpc.custom_vpc.id
  cidr_block        = var.priv_subnet1_cidr
  availability_zone = var.az1

  tags = {
    Name = "Private_Subnet1"
  }
}

resource "aws_subnet" "private_subnet2" {
  vpc_id            = aws_vpc.custom_vpc.id
  cidr_block        = var.priv_subnet2_cidr
  availability_zone = var.az2

  tags = {
    Name = "Private_Subnet2"
  }
}


#################### TASK 2 ######################
# create 2 Elastic IPs 
resource "aws_eip" "eip1" {
  domain = "vpc"
  tags = {
    Name = "EIP1"
  }
}

resource "aws_eip" "eip2" {
  domain = "vpc"
  tags = {
    Name = "EIP2"
  }
}

# Create 2 NAT Gateways
resource "aws_nat_gateway" "nat_gw1" {
  allocation_id = aws_eip.eip1.id
  subnet_id     = aws_subnet.public_subnet1.id

  tags = {
    Name = "NATGW1"
  }

  # To ensure proper ordering, it is recommended to add an explicit dependency
  # on the Internet Gateway for the VPC.
  depends_on = [aws_internet_gateway.igw]
}

resource "aws_nat_gateway" "nat_gw2" {
  allocation_id = aws_eip.eip2.id
  subnet_id     = aws_subnet.public_subnet2.id

  tags = {
    Name = "NATGW2"
  }

  depends_on = [aws_internet_gateway.igw]
}


# Create 2 route tables for private subnets
resource "aws_route_table" "private_rt1" {
  vpc_id = aws_vpc.custom_vpc.id

  route {
    cidr_block     = var.default_route_cidr
    nat_gateway_id = aws_nat_gateway.nat_gw1.id
  }

  tags = {
    Name = "Private_RT_1"
  }
}

resource "aws_route_table" "private_rt2" {
  vpc_id = aws_vpc.custom_vpc.id

  route {
    cidr_block     = var.default_route_cidr
    nat_gateway_id = aws_nat_gateway.nat_gw2.id
  }

  tags = {
    Name = "Private_RT_2"
  }
}

# Associate the private route tables with the private subnets
resource "aws_route_table_association" "private_rt_assoc1" {
  subnet_id      = aws_subnet.private_subnet1.id
  route_table_id = aws_route_table.private_rt1.id
}

resource "aws_route_table_association" "private_rt_assoc2" {
  subnet_id      = aws_subnet.private_subnet2.id
  route_table_id = aws_route_table.private_rt2.id
}

##################### TASK 3 ######################
# Create 2 security groups
resource "aws_security_group" "websg" {
  name        = "WebSG"
  description = "Allows HTTP inbound and all traffic outbound"
  vpc_id      = aws_vpc.custom_vpc.id

  tags = {
    Name = "WebSG"
  }
}

resource "aws_vpc_security_group_ingress_rule" "websg_ingress" {
  security_group_id            = aws_security_group.websg.id
  referenced_security_group_id = aws_security_group.albsg.id
  from_port                    = 80
  to_port                      = 80
  ip_protocol                  = "tcp"
}

resource "aws_vpc_security_group_egress_rule" "websg_egress" {
  security_group_id = aws_security_group.websg.id
  cidr_ipv4         = var.default_route_cidr
  ip_protocol       = "-1"
}

resource "aws_security_group" "albsg" {
  name        = "ALBSG"
  description = "Allows HTTP inbound and all traffic outbound"
  vpc_id      = aws_vpc.custom_vpc.id

  tags = {
    Name = "ALBSG"
  }
}

resource "aws_vpc_security_group_ingress_rule" "albsg_ingress" {
  security_group_id = aws_security_group.albsg.id
  cidr_ipv4         = var.default_route_cidr
  from_port         = 80
  to_port           = 80
  ip_protocol       = "tcp"
}

resource "aws_vpc_security_group_egress_rule" "albsg_egress" {
  security_group_id = aws_security_group.albsg.id
  cidr_ipv4         = var.default_route_cidr
  ip_protocol       = "-1"
}

###################### TASK 4 ######################
# Create an instance profile that will use an IAM Role to allow the instances to connect to SSM
resource "aws_iam_role" "ec2_ssm" {
  name = "EC2_SSM"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = "sts:AssumeRole"
        Principal = {
          Service = "ec2.amazonaws.com"
        }
      },
    ]
  })
}

resource "aws_iam_role_policy_attachment" "ec2_ssm_attach" {
  role       = aws_iam_role.ec2_ssm.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "lt_profile" {
  name = "LT_Profile"
  role = aws_iam_role.ec2_ssm.name
}

####################### TASK 5 ######################
# Create High Availability using an Application Load Balancer
resource "aws_lb_target_group" "webtg" {
  name     = "WebTG"
  port     = 80
  protocol = "HTTP"
  vpc_id   = aws_vpc.custom_vpc.id

  health_check {
    path     = "/"
    protocol = "HTTP"
    matcher  = "200"
  }

  deregistration_delay = 30
}

resource "aws_lb" "webalb" {
  name               = "WebALB"
  internal           = false
  load_balancer_type = "application"
  security_groups    = [aws_security_group.albsg.id]
  subnets            = [aws_subnet.public_subnet1.id, aws_subnet.public_subnet2.id]
}

resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.webalb.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.webtg.arn
  }
}

####################### TASK 6 ######################

data "aws_ami" "al2023" {
  most_recent = true
  owners      = ["amazon"]

  filter {
    name   = "name"
    values = ["al2023-ami-2023.*-x86_64"]
  }
}

resource "aws_launch_template" "web_lt" {
  name_prefix   = "WebLT-"
  image_id      = data.aws_ami.al2023.id
  instance_type = var.instance_type

  vpc_security_group_ids = [aws_security_group.websg.id]

  iam_instance_profile {
    name = aws_iam_instance_profile.lt_profile.name
  }

  user_data = base64encode(file("${path.module}/userdata.sh"))

  tag_specifications {
    resource_type = "instance"
    tags          = { Name = "Web_Server" } # this gives instances names in the console
  }
}

resource "aws_autoscaling_group" "asg" {
  name                = "ASG"
  max_size            = 4
  min_size            = 1
  desired_capacity    = 2
  vpc_zone_identifier = [aws_subnet.private_subnet1.id, aws_subnet.private_subnet2.id]

  target_group_arns = [aws_lb_target_group.webtg.arn]

  health_check_type         = "ELB"
  health_check_grace_period = 300

  launch_template {
    id      = aws_launch_template.web_lt.id
    version = "$Latest"
  }

  depends_on = [
    aws_route_table_association.private_rt_assoc1,
    aws_route_table_association.private_rt_assoc2,
  ]
}

########################### TASK 7 ######################

data "aws_instances" "web" {
  instance_tags = {
    "aws:autoscaling:groupName" = aws_autoscaling_group.asg.name
  }
  instance_state_names = ["running"]
  depends_on           = [aws_autoscaling_group.asg]
}

