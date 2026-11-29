# Basic example — charge AI bots for one path of a CloudFront distribution with
# AWS WAF AI traffic monetization, in TEST mode (Base Sepolia, test USDC).
#
# Everything is free for humans. Requests under /anything/premium/ that Bot
# Control labels as AI bots cost 3x the base price; other labelled bots pay the
# base price. Evaluation stops at the first matching monetize rule.
#
# CLOUDFRONT-scope web ACLs require the module's provider to be in us-east-1.

provider "aws" {
  region = "us-east-1"
}

variable "wallet_address" {
  description = "Payee wallet on Base Sepolia (0x...)."
  type        = string
}

module "x402_waf" {
  source = "../../"

  payment_networks = [{
    chain          = "BASE_SEPOLIA"
    wallet_address = var.wallet_address
    price          = "0.001"
  }]

  rules = {
    ai-bots-premium = {
      priority         = 10
      price_multiplier = 3
      path_prefix      = "/anything/premium/"
      bot_label        = "awswaf:managed:aws:bot-control:bot:category:ai"
    }
    other-bots-premium = {
      priority    = 20
      path_prefix = "/anything/premium/"
      bot_label   = "awswaf:managed:aws:bot-control:bot:" # namespace: any bot
    }
  }

  namespace = "myorg"
  name      = "paywall"
}

resource "aws_cloudfront_distribution" "this" {
  #checkov:skip=CKV_AWS_86:Example only; enable access logging in real deployments.
  #checkov:skip=CKV_AWS_174:Example uses the default *.cloudfront.net certificate.
  #checkov:skip=CKV2_AWS_42:Example uses the default *.cloudfront.net certificate.
  #checkov:skip=CKV_AWS_305:Origin is an API, no default root object.
  #checkov:skip=CKV_AWS_310:Example has a single origin.
  #checkov:skip=CKV_AWS_374:Example has no geo restriction.
  #checkov:skip=CKV2_AWS_32:Example has no response headers policy.

  enabled = true
  comment = "x402-waf basic example"

  # The module's web ACL, by ARN.
  web_acl_id = module.x402_waf.web_acl_arn

  origin {
    origin_id   = "httpbin"
    domain_name = "httpbin.org"

    custom_origin_config {
      http_port              = 80
      https_port             = 443
      origin_protocol_policy = "https-only"
      origin_ssl_protocols   = ["TLSv1.2"]
    }
  }

  # Caching is disabled to keep the example simple. How WAF settlement
  # interacts with cache hits on monetized paths is untested here; verify it
  # in TEST mode before enabling caching on a paid path.
  default_cache_behavior {
    target_origin_id       = "httpbin"
    viewer_protocol_policy = "redirect-to-https"
    allowed_methods        = ["GET", "HEAD"]
    cached_methods         = ["GET", "HEAD"]
    cache_policy_id        = data.aws_cloudfront_cache_policy.disabled.id
  }

  restrictions {
    geo_restriction {
      restriction_type = "none"
    }
  }

  viewer_certificate {
    cloudfront_default_certificate = true
  }
}

data "aws_cloudfront_cache_policy" "disabled" {
  name = "Managed-CachingDisabled"
}

output "paid_url" {
  description = "Request this as a bot (or any client matching a monetize rule) to see the 402 challenge."
  value       = "https://${aws_cloudfront_distribution.this.domain_name}/anything/premium/hello"
}

output "currency_mode" {
  description = "Switch the WAF revenue dashboard environment to match."
  value       = module.x402_waf.currency_mode
}
