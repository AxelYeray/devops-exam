# IAM con mínimo privilegio: cada rol solo puede tocar los recursos de su ambiente.
# No hay políticas administradas amplias ni "Resource: *" salvo donde la API no
# admite recursos (ecr:GetAuthorizationToken, ecs:RegisterTaskDefinition/DescribeTaskDefinition).

locals {
  connection_actions = ["codestar-connections:UseConnection", "codeconnections:UseConnection"]
}

data "aws_iam_policy_document" "assume" {
  for_each = toset(["ecs-tasks", "lambda", "codebuild", "codepipeline"])
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["${each.key}.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [local.account_id]
    }
  }
}

# ---------------- ECS task execution role ----------------
resource "aws_iam_role" "ecs_execution" {
  name               = "${local.name}-ecs-exec"
  assume_role_policy = data.aws_iam_policy_document.assume["ecs-tasks"].json
}

data "aws_iam_policy_document" "ecs_execution" {
  statement {
    sid       = "EcrAuth"
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"]
  }
  statement {
    sid       = "PullImagen"
    actions   = ["ecr:BatchGetImage", "ecr:GetDownloadUrlForLayer", "ecr:BatchCheckLayerAvailability"]
    resources = [aws_ecr_repository.app_ecs.arn]
  }
  statement {
    sid       = "Logs"
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["${aws_cloudwatch_log_group.ecs.arn}:*"]
  }
}

resource "aws_iam_role_policy" "ecs_execution" {
  role   = aws_iam_role.ecs_execution.id
  policy = data.aws_iam_policy_document.ecs_execution.json
}

# ---------------- Lambda execution role ----------------
resource "aws_iam_role" "lambda" {
  name               = "${local.name}-lambda"
  assume_role_policy = data.aws_iam_policy_document.assume["lambda"].json
}

data "aws_iam_policy_document" "lambda" {
  statement {
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["${aws_cloudwatch_log_group.lambda.arn}:*"]
  }
}

resource "aws_iam_role_policy" "lambda" {
  role   = aws_iam_role.lambda.id
  policy = data.aws_iam_policy_document.lambda.json
}

# ---------------- CodeBuild: app-ecs (build + push) ----------------
resource "aws_iam_role" "cb_ecs" {
  name               = "${local.name}-cb-ecs"
  assume_role_policy = data.aws_iam_policy_document.assume["codebuild"].json
}

data "aws_iam_policy_document" "cb_ecs" {
  statement {
    sid       = "Logs"
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["${aws_cloudwatch_log_group.codebuild["ecs-build"].arn}:*"]
  }
  statement {
    sid       = "Artefactos"
    actions   = ["s3:GetObject", "s3:GetObjectVersion", "s3:PutObject"]
    resources = ["${aws_s3_bucket.artifacts.arn}/*"]
  }
  statement {
    sid       = "BucketMeta"
    actions   = ["s3:GetBucketLocation", "s3:GetBucketAcl"]
    resources = [aws_s3_bucket.artifacts.arn]
  }
  statement {
    sid       = "EcrAuth"
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"]
  }
  statement {
    sid = "EcrPush"
    actions = [
      "ecr:BatchCheckLayerAvailability", "ecr:InitiateLayerUpload", "ecr:UploadLayerPart",
      "ecr:CompleteLayerUpload", "ecr:PutImage", "ecr:BatchGetImage", "ecr:GetDownloadUrlForLayer",
    ]
    resources = [aws_ecr_repository.app_ecs.arn]
  }
}

resource "aws_iam_role_policy" "cb_ecs" {
  role   = aws_iam_role.cb_ecs.id
  policy = data.aws_iam_policy_document.cb_ecs.json
}

# ---------------- CodeBuild: app-lambda build (solo empaqueta) ----------------
resource "aws_iam_role" "cb_lambda_build" {
  name               = "${local.name}-cb-lambda-build"
  assume_role_policy = data.aws_iam_policy_document.assume["codebuild"].json
}

data "aws_iam_policy_document" "cb_lambda_build" {
  statement {
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["${aws_cloudwatch_log_group.codebuild["lambda-build"].arn}:*"]
  }
  statement {
    actions   = ["s3:GetObject", "s3:GetObjectVersion", "s3:PutObject"]
    resources = ["${aws_s3_bucket.artifacts.arn}/*"]
  }
}

resource "aws_iam_role_policy" "cb_lambda_build" {
  role   = aws_iam_role.cb_lambda_build.id
  policy = data.aws_iam_policy_document.cb_lambda_build.json
}

# ---------------- CodeBuild: app-lambda deploy (actualiza la función) ----------------
resource "aws_iam_role" "cb_lambda_deploy" {
  name               = "${local.name}-cb-lambda-deploy"
  assume_role_policy = data.aws_iam_policy_document.assume["codebuild"].json
}

data "aws_iam_policy_document" "cb_lambda_deploy" {
  statement {
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["${aws_cloudwatch_log_group.codebuild["lambda-deploy"].arn}:*"]
  }
  statement {
    actions   = ["s3:GetObject", "s3:GetObjectVersion"]
    resources = ["${aws_s3_bucket.artifacts.arn}/*"]
  }
  statement {
    sid = "DesplegarSoloEstaFuncion"
    actions = [
      "lambda:UpdateFunctionCode", "lambda:GetFunction", "lambda:GetFunctionConfiguration",
      "lambda:PublishVersion", "lambda:UpdateAlias", "lambda:GetAlias", "lambda:InvokeFunction",
    ]
    resources = [aws_lambda_function.app.arn, "${aws_lambda_function.app.arn}:*"]
  }
}

resource "aws_iam_role_policy" "cb_lambda_deploy" {
  role   = aws_iam_role.cb_lambda_deploy.id
  policy = data.aws_iam_policy_document.cb_lambda_deploy.json
}

# ---------------- CodePipeline ----------------
resource "aws_iam_role" "pipeline" {
  name               = "${local.name}-pipeline"
  assume_role_policy = data.aws_iam_policy_document.assume["codepipeline"].json
}

data "aws_iam_policy_document" "pipeline" {
  statement {
    sid       = "Artefactos"
    actions   = ["s3:GetObject", "s3:GetObjectVersion", "s3:PutObject", "s3:GetBucketVersioning"]
    resources = [aws_s3_bucket.artifacts.arn, "${aws_s3_bucket.artifacts.arn}/*"]
  }
  statement {
    sid       = "GitHub"
    actions   = local.connection_actions
    resources = [var.github_connection_arn]
  }
  statement {
    sid       = "CodeBuild"
    actions   = ["codebuild:StartBuild", "codebuild:BatchGetBuilds"]
    resources = [for p in aws_codebuild_project.this : p.arn]
  }
  statement {
    sid       = "EcsDeployServicio"
    actions   = ["ecs:DescribeServices", "ecs:UpdateService"]
    resources = [aws_ecs_service.app_ecs.id]
  }
  statement {
    sid       = "EcsTaskDef"
    actions   = ["ecs:RegisterTaskDefinition", "ecs:DescribeTaskDefinition", "ecs:DescribeTasks", "ecs:ListTasks"]
    resources = ["*"] # la API no admite ARN de recurso en RegisterTaskDefinition
  }
  statement {
    sid       = "EcsTags"
    actions   = ["ecs:TagResource"]
    resources = ["arn:${local.partition}:ecs:${var.region}:${local.account_id}:task-definition/${aws_ecs_task_definition.app_ecs.family}:*"]
  }
  statement {
    sid       = "PassRoleSoloAEcs"
    actions   = ["iam:PassRole"]
    resources = [aws_iam_role.ecs_execution.arn]
    condition {
      test     = "StringEquals"
      variable = "iam:PassedToService"
      values   = ["ecs-tasks.amazonaws.com"]
    }
  }
}

resource "aws_iam_role_policy" "pipeline" {
  role   = aws_iam_role.pipeline.id
  policy = data.aws_iam_policy_document.pipeline.json
}
