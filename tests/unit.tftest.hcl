# Unit tests for terraform-aws-x402-waf.
# These run with `command = plan` against a mocked provider: no real resources.

mock_provider "aws" {
  mock_data "aws_region" {
    defaults = {
      region = "us-east-1"
    }
  }
}

variables {
  namespace = "test"
  name      = "paywall"
  payment_networks = [{
    chain          = "BASE_SEPOLIA"
    wallet_address = "0x61A87C2387c249840610bccB40253DbD411AD572"
  }]
}

# --- Currency mode ---

run "test_chains_derive_test_mode" {
  command = plan

  assert {
    condition     = output.currency_mode == "TEST" && aws_wafv2_web_acl.this.monetization_config[0].currency_mode == "TEST"
    error_message = "BASE_SEPOLIA must produce currency_mode TEST."
  }

  assert {
    condition     = aws_wafv2_web_acl.this.scope == "CLOUDFRONT" && aws_wafv2_web_acl.this.name == "test-paywall"
    error_message = "Web ACL must be CLOUDFRONT scope and named from module.this.id."
  }
}

run "real_chains_derive_real_mode" {
  command = plan

  variables {
    payment_networks = [
      { chain = "BASE", wallet_address = "0x61A87C2387c249840610bccB40253DbD411AD572", price = "0.01" },
      { chain = "SOLANA", wallet_address = "7xKXtg2CW87d97TXJSDpbD5jBkheTqA83TZRuJosgAsU" },
    ]
  }

  assert {
    condition     = output.currency_mode == "REAL"
    error_message = "BASE + SOLANA must produce currency_mode REAL."
  }

  assert {
    condition     = length(one(aws_wafv2_web_acl.this.monetization_config).crypto_config[0].payment_network) == 2
    error_message = "Both payment networks must be rendered."
  }
}

# --- Bot Control ---

run "bot_control_is_first_and_count_only" {
  command = plan

  assert {
    condition     = length([for r in aws_wafv2_web_acl.this.rule : r if r.name == "bot-control" && r.priority == 0]) == 1
    error_message = "Bot Control must be present at priority 0 by default."
  }

  assert {
    condition     = length(one([for r in aws_wafv2_web_acl.this.rule : r if r.name == "bot-control"]).override_action[0].none) == 1
    error_message = "Bot Control group override must be none; Count is applied per rule."
  }

  assert {
    condition     = length(one([for r in aws_wafv2_web_acl.this.rule : r if r.name == "bot-control"]).statement[0].managed_rule_group_statement[0].rule_action_override) == 37
    error_message = "Every Bot Control rule (37) must be overridden."
  }

  assert {
    condition     = alltrue([for o in one([for r in aws_wafv2_web_acl.this.rule : r if r.name == "bot-control"]).statement[0].managed_rule_group_statement[0].rule_action_override : length(o.action_to_use[0].count) == 1])
    error_message = "Every Bot Control rule override must be Count (labels only)."
  }
}

run "bot_control_can_be_disabled_for_path_only_rules" {
  command = plan

  variables {
    bot_control = { enabled = false }
    rules = {
      paid-api = { priority = 10, path_prefix = "/api/" }
    }
  }

  assert {
    condition     = length(aws_wafv2_web_acl.this.rule) == 1 && output.rule_names == tolist(["paid-api"])
    error_message = "Only the path rule should remain when Bot Control is disabled."
  }
}

# --- Rules ---

run "tiered_rules_render_actions_and_statements" {
  command = plan

  variables {
    rules = {
      ai-premium = {
        priority         = 10
        price_multiplier = 5
        path_prefix      = "/premium/"
        bot_label        = "awswaf:managed:aws:bot-control:bot:category:ai"
      }
      other-bots = {
        priority  = 20
        bot_label = "awswaf:managed:aws:bot-control:bot:"
      }
      free-docs = {
        priority    = 30
        action      = "allow"
        path_prefix = "/docs/"
      }
    }
  }

  assert {
    condition     = one([for r in aws_wafv2_web_acl.this.rule : r if r.name == "ai-premium"]).action[0].monetize[0].price_multiplier == "5" && length(one([for r in aws_wafv2_web_acl.this.rule : r if r.name == "ai-premium"]).statement[0].and_statement) == 1
    error_message = "ai-premium must monetize at multiplier 5 with an AND of path and label."
  }

  assert {
    condition     = one([for r in aws_wafv2_web_acl.this.rule : r if r.name == "other-bots"]).action[0].monetize[0].price_multiplier == "1" && length(one([for r in aws_wafv2_web_acl.this.rule : r if r.name == "other-bots"]).statement[0].label_match_statement) == 1
    error_message = "other-bots must be a label-only rule monetized at the base price."
  }

  assert {
    condition     = one([for r in aws_wafv2_web_acl.this.rule : r if r.name == "other-bots"]).statement[0].label_match_statement[0].scope == "NAMESPACE"
    error_message = "A bot_label ending in ':' must match with NAMESPACE scope."
  }

  assert {
    condition     = one([for r in aws_wafv2_web_acl.this.rule : r if r.name == "ai-premium"]).statement[0].and_statement[0].statement[1].label_match_statement[0].scope == "LABEL"
    error_message = "A bot_label ending in a label name must match with LABEL scope."
  }

  assert {
    condition     = length(one([for r in aws_wafv2_web_acl.this.rule : r if r.name == "free-docs"]).action[0].allow) == 1 && length(one([for r in aws_wafv2_web_acl.this.rule : r if r.name == "free-docs"]).statement[0].byte_match_statement) == 1
    error_message = "free-docs must be a path-only allow rule."
  }

  assert {
    condition     = output.rule_names == tolist(["bot-control", "ai-premium", "other-bots", "free-docs"])
    error_message = "rule_names must list bot-control first, then the configured rules."
  }
}

# --- Guards and validation ---

run "rejects_non_us_east_1_provider" {
  command = plan

  override_data {
    target = data.aws_region.current
    values = {
      region = "eu-west-1"
    }
  }

  expect_failures = [terraform_data.region_guard]
}

run "rejects_mixed_test_and_real_chains" {
  command = plan

  variables {
    payment_networks = [
      { chain = "BASE", wallet_address = "0x61A87C2387c249840610bccB40253DbD411AD572" },
      { chain = "SOLANA_DEVNET", wallet_address = "7xKXtg2CW87d97TXJSDpbD5jBkheTqA83TZRuJosgAsU" },
    ]
  }

  expect_failures = [var.payment_networks]
}

run "rejects_sub_minimum_price" {
  command = plan

  variables {
    payment_networks = [{
      chain          = "BASE_SEPOLIA"
      wallet_address = "0x61A87C2387c249840610bccB40253DbD411AD572"
      price          = "0.0001"
    }]
  }

  expect_failures = [var.payment_networks]
}

run "rejects_bad_evm_wallet" {
  command = plan

  variables {
    payment_networks = [{
      chain          = "BASE"
      wallet_address = "not-a-wallet"
    }]
  }

  expect_failures = [var.payment_networks]
}

run "rejects_duplicate_priorities" {
  command = plan

  variables {
    rules = {
      a = { priority = 10, path_prefix = "/a/" }
      b = { priority = 10, path_prefix = "/b/" }
    }
  }

  expect_failures = [var.rules]
}

run "rejects_rule_without_matcher" {
  command = plan

  variables {
    rules = {
      a = { priority = 10 }
    }
  }

  expect_failures = [var.rules]
}

run "rejects_multiplier_out_of_range" {
  command = plan

  variables {
    rules = {
      a = { priority = 10, path_prefix = "/a/", price_multiplier = 101 }
    }
  }

  expect_failures = [var.rules]
}

run "rejects_label_rule_without_bot_control" {
  command = plan

  variables {
    bot_control = { enabled = false }
    rules = {
      a = { priority = 10, bot_label = "awswaf:managed:aws:bot-control:bot:" }
    }
  }

  expect_failures = [aws_wafv2_web_acl.this]
}

# --- Logging ---

run "logging_is_off_by_default" {
  command = plan

  assert {
    condition     = length(aws_wafv2_web_acl_logging_configuration.this) == 0
    error_message = "No logging configuration without log_destination_arn."
  }
}

run "logging_redacts_payment_signature" {
  command = plan

  variables {
    log_destination_arn = "arn:aws:logs:us-east-1:123456789012:log-group:aws-waf-logs-paywall"
  }

  assert {
    condition     = length(aws_wafv2_web_acl_logging_configuration.this) == 1
    error_message = "Logging configuration must be created when log_destination_arn is set."
  }

  assert {
    condition     = contains([for f in aws_wafv2_web_acl_logging_configuration.this[0].redacted_fields : f.single_header[0].name], "payment-signature")
    error_message = "payment-signature must be redacted from WAF logs."
  }
}

run "rejects_log_destination_without_prefix" {
  command = plan

  variables {
    log_destination_arn = "arn:aws:logs:us-east-1:123456789012:log-group:paywall"
  }

  expect_failures = [var.log_destination_arn]
}
