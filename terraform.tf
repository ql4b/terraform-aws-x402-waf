terraform {
  required_version = ">= 1.4"

  required_providers {
    aws = {
      # 6.69.0 added the `monetize` rule action and `monetization_config` to
      # aws_wafv2_web_acl (hashicorp/terraform-provider-aws#48419).
      source  = "hashicorp/aws"
      version = ">= 6.69.0"
    }
  }
}
