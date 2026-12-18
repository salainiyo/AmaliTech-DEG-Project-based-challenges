resource "aws_security_group" "db" {
  name        = "db-sg"
  description = "Allow PostgreSQL only from the web security group"
  vpc_id      = aws_vpc.main.id

  ingress {
    description     = "PostgreSQL from web-sg"
    from_port       = 5432
    to_port         = 5432
    protocol        = "tcp"
    security_groups = [aws_security_group.web.id]
  }

  tags = {
    Name = "db-sg"
  }
}

resource "aws_db_subnet_group" "main" {
  name       = "vela-db-subnet-group"
  subnet_ids = aws_subnet.private[*].id

  tags = {
    Name = "vela-db-subnet-group"
  }
}

resource "aws_db_instance" "main" {
  identifier             = "vela-db"
  engine                 = "postgres"
  engine_version         = "15"
  instance_class         = var.db_instance_class
  allocated_storage      = 20
  db_name                = var.db_name
  username               = var.db_username
  password               = var.db_password
  db_subnet_group_name   = aws_db_subnet_group.main.name
  vpc_security_group_ids = [aws_security_group.db.id]
  publicly_accessible    = false
  skip_final_snapshot    = true

  tags = {
    Name = "vela-db"
  }
}
