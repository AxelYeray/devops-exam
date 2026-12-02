# Lambda: Terraform crea la función con el código inicial; después el pipeline
# es dueño del código (ignore_changes) y publica versiones + mueve el alias "live".

data "archive_file" "lambda_seed" {
  type        = "zip"
  output_path = "${path.module}/.build/app-lambda-seed.zip"

  source {
    content  = file("${path.module}/../../app-lambda/index.js")
    filename = "index.js"
  }
  source {
    content  = file("${path.module}/../../app-lambda/package.json")
    filename = "package.json"
  }
}

resource "aws_cloudwatch_log_group" "lambda" {
  name              = "/aws/lambda/${local.name}-app-lambda"
  retention_in_days = var.log_retention_days
}

resource "aws_lambda_function" "app" {
  function_name    = "${local.name}-app-lambda"
  role             = aws_iam_role.lambda.arn
  runtime          = var.lambda_runtime
  handler          = "index.handler"
  filename         = data.archive_file.lambda_seed.output_path
  source_code_hash = data.archive_file.lambda_seed.output_base64sha256
  memory_size      = 128
  timeout          = 10
  publish          = true
  architectures    = ["x86_64"]

  environment {
    variables = {
      APP_ENV   = var.env
      BASE_PATH = local.lambda_base_path
    }
  }

  logging_config {
    log_format = "Text"
    log_group  = aws_cloudwatch_log_group.lambda.name
  }

  lifecycle {
    ignore_changes = [filename, source_code_hash] # el código lo actualiza el pipeline
  }
}

resource "aws_lambda_alias" "live" {
  name             = "live"
  function_name    = aws_lambda_function.app.function_name
  function_version = aws_lambda_function.app.version

  lifecycle {
    ignore_changes = [function_version] # lo mueve el pipeline
  }
}
