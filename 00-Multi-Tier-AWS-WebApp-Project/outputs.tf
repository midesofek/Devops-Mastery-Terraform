output "alb_dns_name" {
  value = aws_lb.webalb.dns_name
}

output "instance_ids" {
  value = data.aws_instances.web.ids
}