output "web_security_group_id" {
  description = "ID of the web security group."
  value       = aws_security_group.web.id
}

output "role_arn" {
  description = "ARN of the EC2 IAM role."
  value       = aws_iam_role.web.arn
}

output "instance_public_ip" {
  description = "Public IP address of the EC2 instance."
  value       = aws_instance.web.public_ip
}
