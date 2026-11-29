# ---------------------------------------------------------------------------
# x402 paywall as an AWS WAF web ACL (AI traffic monetization).
#
# AWS WAF prices, verifies and settles x402 payments itself: an unpaid request
# that matches a `monetize` rule gets a 402 from WAF, a paid one is verified,
# served by the origin and settled only if the origin answered 2xx. There is no
# Lambda@Edge and no origin code. Settlement goes through the Coinbase CDP
# facilitator that WAF operates.
#
# The module owns the web ACL only. Attach it to your own distribution with
# `web_acl_id = module.<name>.web_acl_arn`.
# ---------------------------------------------------------------------------

data "aws_region" "current" {}

# CLOUDFRONT-scope web ACLs, and so AI traffic monetization, live in
# us-east-1. Pass a us-east-1 provider when the caller's default is elsewhere.
resource "terraform_data" "region_guard" {
  lifecycle {
    precondition {
      condition     = data.aws_region.current.region == "us-east-1"
      error_message = "terraform-aws-x402-waf must be instantiated with a us-east-1 AWS provider (CLOUDFRONT scope requirement). Pass providers = { aws = aws.us_east_1 }."
    }
  }
}

locals {
  test_chains = ["BASE_SEPOLIA", "SOLANA_DEVNET"]

  # One currency mode per web ACL, derived from the chains (validated to be
  # all-test or all-real).
  currency_mode = contains(local.test_chains, var.payment_networks[0].chain) ? "TEST" : "REAL"

  uses_labels = anytrue([for k, r in var.rules : r.bot_label != null])
}

resource "aws_wafv2_web_acl" "this" {
  #checkov:skip=CKV_AWS_192:Paywall-only web ACL; baseline protections (KnownBadInputs/Log4j) are not in scope for this module yet.
  name = module.this.id
  # WAF descriptions allow only [\w+=:#@/\-,.] and spaces: no parentheses.
  description = "x402 paywall, AWS WAF AI traffic monetization, ${local.currency_mode} mode"
  scope       = "CLOUDFRONT"
  tags        = module.this.tags

  default_action {
    dynamic "allow" {
      for_each = var.default_action == "allow" ? [1] : []
      content {}
    }
    dynamic "block" {
      for_each = var.default_action == "block" ? [1] : []
      content {}
    }
  }

  monetization_config {
    currency_mode = local.currency_mode

    crypto_config {
      dynamic "payment_network" {
        for_each = var.payment_networks
        content {
          chain          = payment_network.value.chain
          wallet_address = payment_network.value.wallet_address

          prices {
            amount   = payment_network.value.price
            currency = "USDC"
          }
        }
      }
    }
  }

  # Bot Control runs first, in Count mode, so it only labels requests. The
  # rules below price or admit traffic by those labels.
  dynamic "rule" {
    for_each = var.bot_control.enabled ? [var.bot_control] : []
    content {
      name     = "bot-control"
      priority = 0

      override_action {
        count {}
      }

      statement {
        managed_rule_group_statement {
          name        = "AWSManagedRulesBotControlRuleSet"
          vendor_name = "AWS"

          managed_rule_group_configs {
            aws_managed_rules_bot_control_rule_set {
              inspection_level = rule.value.inspection_level
            }
          }
        }
      }

      visibility_config {
        cloudwatch_metrics_enabled = true
        metric_name                = "${module.this.id}-bot-control"
        sampled_requests_enabled   = true
      }
    }
  }

  dynamic "rule" {
    for_each = var.rules
    content {
      name     = rule.key
      priority = rule.value.priority

      action {
        dynamic "monetize" {
          for_each = rule.value.action == "monetize" ? [rule.value.price_multiplier] : []
          content {
            price_multiplier = tostring(monetize.value)
          }
        }
        dynamic "allow" {
          for_each = rule.value.action == "allow" ? [1] : []
          content {}
        }
        dynamic "block" {
          for_each = rule.value.action == "block" ? [1] : []
          content {}
        }
        dynamic "count" {
          for_each = rule.value.action == "count" ? [1] : []
          content {}
        }
      }

      statement {
        # path only
        dynamic "byte_match_statement" {
          for_each = rule.value.path_prefix != null && rule.value.bot_label == null ? [rule.value.path_prefix] : []
          content {
            search_string         = byte_match_statement.value
            positional_constraint = "STARTS_WITH"

            field_to_match {
              uri_path {}
            }

            text_transformation {
              priority = 0
              type     = "NONE"
            }
          }
        }

        # label only
        dynamic "label_match_statement" {
          for_each = rule.value.bot_label != null && rule.value.path_prefix == null ? [rule.value.bot_label] : []
          content {
            scope = endswith(label_match_statement.value, ":") ? "NAMESPACE" : "LABEL"
            key   = label_match_statement.value
          }
        }

        # path AND label
        dynamic "and_statement" {
          for_each = rule.value.path_prefix != null && rule.value.bot_label != null ? [rule.value] : []
          content {
            statement {
              byte_match_statement {
                search_string         = and_statement.value.path_prefix
                positional_constraint = "STARTS_WITH"

                field_to_match {
                  uri_path {}
                }

                text_transformation {
                  priority = 0
                  type     = "NONE"
                }
              }
            }
            statement {
              label_match_statement {
                scope = endswith(and_statement.value.bot_label, ":") ? "NAMESPACE" : "LABEL"
                key   = and_statement.value.bot_label
              }
            }
          }
        }
      }

      visibility_config {
        cloudwatch_metrics_enabled = true
        metric_name                = "${module.this.id}-${rule.key}"
        sampled_requests_enabled   = true
      }
    }
  }

  visibility_config {
    cloudwatch_metrics_enabled = true
    metric_name                = module.this.id
    sampled_requests_enabled   = true
  }

  lifecycle {
    precondition {
      condition     = !local.uses_labels || var.bot_control.enabled
      error_message = "A rule matches on bot_label but bot_control.enabled is false: nothing would apply the labels. Enable Bot Control or match on path_prefix only."
    }
  }

  depends_on = [terraform_data.region_guard]
}

# ---------------------------------------------------------------------------
# Optional logging
# ---------------------------------------------------------------------------

resource "aws_wafv2_web_acl_logging_configuration" "this" {
  count = var.log_destination_arn != null ? 1 : 0

  resource_arn            = aws_wafv2_web_acl.this.arn
  log_destination_configs = [var.log_destination_arn]

  # payment-signature carries a signed payment authorization; never log it.
  dynamic "redacted_fields" {
    for_each = ["payment-signature", "authorization", "cookie"]
    content {
      single_header {
        name = redacted_fields.value
      }
    }
  }
}
