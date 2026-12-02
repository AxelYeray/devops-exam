# CI/CD: un pipeline por servicio y por ambiente (V2, disparado por push a la rama
# del ambiente y filtrado por carpeta, así un cambio en app-ecs/ no redespliega Lambda).
#
#   app-ecs:    Source (GitHub) -> Build (CodeBuild: test, docker, ECR) -> [Aprobación] -> Deploy (ECS)
#   app-lambda: Source (GitHub) -> Build (CodeBuild: test, zip)         -> [Aprobación] -> Deploy (CodeBuild: versión + alias)

resource "aws_s3_bucket" "artifacts" {
  bucket        = "${local.name}-artifacts-${local.account_id}"
  force_destroy = true
}

resource "aws_s3_bucket_public_access_block" "artifacts" {
  bucket                  = aws_s3_bucket.artifacts.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "artifacts" {
  bucket = aws_s3_bucket.artifacts.id
  rule {
    apply_server_side_encryption_by_default { sse_algorithm = "AES256" }
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "artifacts" {
  bucket = aws_s3_bucket.artifacts.id
  rule {
    id     = "expirar-artefactos"
    status = "Enabled"
    filter {}
    expiration { days = 30 }
  }
}

# ---------------- CodeBuild ----------------
locals {
  codebuild = {
    "ecs-build" = {
      role       = aws_iam_role.cb_ecs.arn
      buildspec  = "app-ecs/buildspec.yml"
      privileged = true # necesario para docker build
      env = {
        ECR_REPO_URI   = aws_ecr_repository.app_ecs.repository_url
        CONTAINER_NAME = local.ecs_container_name
        APP_ENV        = var.env
      }
    }
    "lambda-build" = {
      role       = aws_iam_role.cb_lambda_build.arn
      buildspec  = "app-lambda/buildspec.yml"
      privileged = false
      env        = { APP_ENV = var.env }
    }
    "lambda-deploy" = {
      role       = aws_iam_role.cb_lambda_deploy.arn
      buildspec  = "buildspec-deploy.yml" # viene dentro del artefacto de Build
      privileged = false
      env = {
        FUNCTION_NAME = aws_lambda_function.app.function_name
        ALIAS_NAME    = aws_lambda_alias.live.name
      }
    }
  }
}

resource "aws_cloudwatch_log_group" "codebuild" {
  for_each          = local.codebuild
  name              = "/codebuild/${local.name}-${each.key}"
  retention_in_days = var.log_retention_days
}

resource "aws_codebuild_project" "this" {
  for_each      = local.codebuild
  name          = "${local.name}-${each.key}"
  service_role  = each.value.role
  build_timeout = 20

  source {
    type      = "CODEPIPELINE"
    buildspec = each.value.buildspec
  }

  artifacts { type = "CODEPIPELINE" }

  environment {
    type            = "LINUX_CONTAINER"
    compute_type    = "BUILD_GENERAL1_SMALL"
    image           = var.codebuild_image
    privileged_mode = each.value.privileged

    dynamic "environment_variable" {
      for_each = each.value.env
      content {
        name  = environment_variable.key
        value = environment_variable.value
      }
    }
  }

  logs_config {
    cloudwatch_logs {
      group_name = aws_cloudwatch_log_group.codebuild[each.key].name
      status     = "ENABLED"
    }
    s3_logs { status = "DISABLED" }
  }
}

# ---------------- CodePipeline ----------------
locals {
  commit_env = jsonencode([{ name = "COMMIT_ID", value = "#{SourceVariables.CommitId}", type = "PLAINTEXT" }])

  pipelines = {
    "app-ecs" = {
      path          = "app-ecs/**"
      build_project = aws_codebuild_project.this["ecs-build"].name
    }
    "app-lambda" = {
      path          = "app-lambda/**"
      build_project = aws_codebuild_project.this["lambda-build"].name
    }
  }
}

resource "aws_codepipeline" "this" {
  for_each       = local.pipelines
  name           = "${local.name}-${each.key}"
  role_arn       = aws_iam_role.pipeline.arn
  pipeline_type  = "V2"
  execution_mode = "QUEUED"

  # El pipeline arranca al crearse: el rol debe tener permisos antes.
  depends_on = [aws_iam_role_policy.pipeline]

  artifact_store {
    location = aws_s3_bucket.artifacts.bucket
    type     = "S3"
  }

  # Solo se dispara con push a la rama del ambiente que toque la carpeta del servicio.
  trigger {
    provider_type = "CodeStarSourceConnection"
    git_configuration {
      source_action_name = "Source"
      push {
        branches { includes = [var.branch] }
        file_paths { includes = [each.value.path] }
      }
    }
  }

  stage {
    name = "Source"
    action {
      name             = "Source"
      category         = "Source"
      owner            = "AWS"
      provider         = "CodeStarSourceConnection"
      version          = "1"
      namespace        = "SourceVariables"
      output_artifacts = ["source"]
      configuration = {
        ConnectionArn    = var.github_connection_arn
        FullRepositoryId = var.github_repo
        BranchName       = var.branch
      }
    }
  }

  stage {
    name = "Build"
    action {
      name             = "Build"
      category         = "Build"
      owner            = "AWS"
      provider         = "CodeBuild"
      version          = "1"
      input_artifacts  = ["source"]
      output_artifacts = ["build"]
      configuration = {
        ProjectName          = each.value.build_project
        EnvironmentVariables = local.commit_env
      }
    }
  }

  dynamic "stage" {
    for_each = var.require_manual_approval ? [1] : []
    content {
      name = "Aprobacion"
      action {
        name     = "AprobarDespliegue"
        category = "Approval"
        owner    = "AWS"
        provider = "Manual"
        version  = "1"
        configuration = {
          CustomData = "Revisar ${each.key} commit #{SourceVariables.CommitId} antes de desplegar en ${var.env}"
        }
      }
    }
  }

  stage {
    name = "Deploy"
    dynamic "action" {
      for_each = each.key == "app-ecs" ? [1] : []
      content {
        name            = "DeployECS"
        category        = "Deploy"
        owner           = "AWS"
        provider        = "ECS"
        version         = "1"
        input_artifacts = ["build"]
        configuration = {
          ClusterName       = aws_ecs_cluster.main.name
          ServiceName       = aws_ecs_service.app_ecs.name
          FileName          = "imagedefinitions.json"
          DeploymentTimeout = "15"
        }
      }
    }
    dynamic "action" {
      for_each = each.key == "app-lambda" ? [1] : []
      content {
        name            = "DeployLambda"
        category        = "Build"
        owner           = "AWS"
        provider        = "CodeBuild"
        version         = "1"
        input_artifacts = ["build"]
        configuration = {
          ProjectName          = aws_codebuild_project.this["lambda-deploy"].name
          EnvironmentVariables = local.commit_env
        }
      }
    }
  }
}
