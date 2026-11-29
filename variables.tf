# ---------------------------------------------------------------------------
# Payment configuration
# ---------------------------------------------------------------------------

variable "payment_networks" {
  type = list(object({
    chain          = string
    wallet_address = string
    price          = optional(string, "0.001")
  }))
  description = <<-EOT
    Networks that receive payments, one or two entries. `chain` is one of
    `BASE`, `SOLANA` (real USDC) or `BASE_SEPOLIA`, `SOLANA_DEVNET` (test
    USDC). `wallet_address` is the payee on that chain. `price` is the base
    price per request in USDC as a decimal string with at most 3 decimals
    (minimum `0.001`); a rule's `price_multiplier` scales it.

    All entries must be real or all test: the web ACL has a single currency
    mode, derived from the chains. Settlement runs through the Coinbase CDP
    x402 facilitator, which AWS WAF operates; it is not configurable.
  EOT

  validation {
    condition     = length(var.payment_networks) >= 1 && length(var.payment_networks) <= 2
    error_message = "payment_networks must have one or two entries."
  }

  validation {
    condition     = alltrue([for n in var.payment_networks : contains(["BASE", "SOLANA", "BASE_SEPOLIA", "SOLANA_DEVNET"], n.chain)])
    error_message = "chain must be one of BASE, SOLANA, BASE_SEPOLIA, SOLANA_DEVNET."
  }

  validation {
    condition     = length(distinct([for n in var.payment_networks : n.chain])) == length(var.payment_networks)
    error_message = "Each chain may appear only once in payment_networks."
  }

  validation {
    condition     = length(distinct([for n in var.payment_networks : contains(["BASE_SEPOLIA", "SOLANA_DEVNET"], n.chain)])) <= 1
    error_message = "Do not mix test chains (BASE_SEPOLIA, SOLANA_DEVNET) with real chains (BASE, SOLANA): the web ACL has one currency mode."
  }

  validation {
    condition = alltrue([
      for n in var.payment_networks :
      contains(["BASE", "BASE_SEPOLIA"], n.chain) ? can(regex("^0x[0-9a-fA-F]{40}$", n.wallet_address)) : can(regex("^[1-9A-HJ-NP-Za-km-z]{32,44}$", n.wallet_address))
    ])
    error_message = "wallet_address must be a 0x-prefixed 20-byte address for BASE/BASE_SEPOLIA, or a base58 address for SOLANA/SOLANA_DEVNET."
  }

  validation {
    condition     = alltrue([for n in var.payment_networks : can(regex("^[0-9]+(\\.[0-9]{1,3})?$", n.price)) && tonumber(n.price) >= 0.001])
    error_message = "price must be a decimal string with at most 3 decimals and a minimum of 0.001 (USDC)."
  }
}

# ---------------------------------------------------------------------------
# Policy
# ---------------------------------------------------------------------------

variable "rules" {
  type = map(object({
    priority         = number
    action           = optional(string, "monetize")
    price_multiplier = optional(number, 1)
    path_prefix      = optional(string)
    bot_label        = optional(string)
  }))
  default     = {}
  description = <<-EOT
    Pricing and access rules, keyed by rule name. WAF evaluates rules by
    ascending `priority` and `monetize`, `allow` and `block` terminate, so put
    the most specific tier first.

    - `priority`: unique, >= 1 (0 is the Bot Control rule group).
    - `action`: `monetize` (default), `allow`, `block` or `count`.
    - `price_multiplier`: whole number 1-100 applied to the base price; only
      used by `monetize`.
    - `path_prefix`: match request paths starting with this (e.g. `/api/`).
    - `bot_label`: match a Bot Control label. A key ending in a label name
      matches that label (`awswaf:managed:aws:bot-control:bot:category:ai`);
      a key ending in `:` matches every label in that namespace
      (`awswaf:managed:aws:bot-control:bot:` for any bot). Requires
      `bot_control.enabled`.

    A rule needs `path_prefix`, `bot_label` or both (both must match).

    Monetize only traffic that is identified as automated: a human browser
    cannot complete a 402 and would be blocked. Pair `monetize` rules with a
    `bot_label` unless the path is machine-only.
  EOT

  validation {
    condition     = alltrue([for k, r in var.rules : can(regex("^[A-Za-z0-9_-]{1,128}$", k))])
    error_message = "Rule names may contain only letters, digits, hyphen and underscore (they become CloudWatch metric names)."
  }

  validation {
    condition     = alltrue([for k, r in var.rules : contains(["monetize", "allow", "block", "count"], r.action)])
    error_message = "action must be one of monetize, allow, block, count."
  }

  validation {
    condition     = alltrue([for k, r in var.rules : r.priority >= 1 && r.priority == floor(r.priority)])
    error_message = "priority must be a whole number >= 1 (priority 0 is reserved for Bot Control)."
  }

  validation {
    condition     = length(distinct([for k, r in var.rules : r.priority])) == length(var.rules)
    error_message = "Rule priorities must be unique."
  }

  validation {
    condition     = alltrue([for k, r in var.rules : r.price_multiplier >= 1 && r.price_multiplier <= 100 && r.price_multiplier == floor(r.price_multiplier)])
    error_message = "price_multiplier must be a whole number from 1 to 100."
  }

  validation {
    condition     = alltrue([for k, r in var.rules : r.path_prefix != null || r.bot_label != null])
    error_message = "Each rule needs a path_prefix, a bot_label, or both."
  }

  validation {
    condition     = alltrue([for k, r in var.rules : r.path_prefix == null ? true : startswith(r.path_prefix, "/")])
    error_message = "path_prefix must start with '/'."
  }

  validation {
    condition     = alltrue([for k, r in var.rules : r.bot_label == null ? true : startswith(r.bot_label, "awswaf:")])
    error_message = "bot_label must be a full AWS WAF label key starting with 'awswaf:' (e.g. awswaf:managed:aws:bot-control:bot:category:ai, or a namespace ending in ':')."
  }
}

variable "bot_control" {
  type = object({
    enabled          = optional(bool, true)
    inspection_level = optional(string, "COMMON")
  })
  default     = {}
  description = <<-EOT
    AWS Managed Rules Bot Control, added at priority 0 with every rule set to Count so it
    only applies labels that `rules[*].bot_label` can match. `inspection_level`
    is `COMMON` or `TARGETED`. Bot Control is billed separately from WAF base
    pricing; see https://aws.amazon.com/waf/pricing/. Set `enabled = false`
    only when every rule matches on `path_prefix` alone.
  EOT

  validation {
    condition     = contains(["COMMON", "TARGETED"], var.bot_control.inspection_level)
    error_message = "bot_control.inspection_level must be COMMON or TARGETED."
  }
}

variable "default_action" {
  type        = string
  default     = "allow"
  description = "Action for requests that match no rule: `allow` (humans and unmatched traffic stay free) or `block`."

  validation {
    condition     = contains(["allow", "block"], var.default_action)
    error_message = "default_action must be allow or block."
  }
}

# ---------------------------------------------------------------------------
# Logging
# ---------------------------------------------------------------------------

variable "log_destination_arn" {
  type        = string
  default     = null
  description = <<-EOT
    ARN of a WAF log destination: a CloudWatch Logs log group whose name starts
    with `aws-waf-logs-`, an S3 bucket whose name starts with `aws-waf-logs-`,
    or a Firehose stream whose name starts with `aws-waf-logs-`. Logs are how
    you see which Bot Control labels your traffic actually carries before
    pricing on them. The `payment-signature`, `authorization` and `cookie`
    headers are always redacted. Leave null to disable logging.
  EOT

  validation {
    condition     = var.log_destination_arn == null || can(regex("^arn:aws[a-z-]*:(logs|s3|firehose):.*aws-waf-logs-", var.log_destination_arn))
    error_message = "log_destination_arn must be a CloudWatch Logs, S3 or Firehose ARN whose resource name starts with 'aws-waf-logs-'."
  }
}
