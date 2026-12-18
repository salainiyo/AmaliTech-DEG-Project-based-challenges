resource "aws_s3_bucket_policy" "assets" {
  bucket = module.storage.bucket_name

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "DenyNonRoleObjectAccess"
        Effect    = "Deny"
        Principal = "*"
        Action = [
          "s3:GetObject",
          "s3:PutObject"
        ]
        Resource = "${module.storage.bucket_arn}/*"
        Condition = {
          ArnNotEquals = {
            "aws:PrincipalArn" = module.compute.role_arn
          }
        }
      }
    ]
  })
}
