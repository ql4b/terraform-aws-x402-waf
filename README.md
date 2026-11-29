# terraform-aws-x402-waf

> Charge AI bots per request with AWS WAF AI traffic monetization

Terraform module that creates a CloudFront-scope AWS WAF web ACL carrying the x402 paywall: a `monetization_config` (payee wallets and base price), AWS Managed Rules Bot Control with every rule overridden to Count, to label traffic, and `monetize` / `allow` / `block` / `count` rules that price or admit requests by path and Bot Control label.

AWS WAF returns the 402, verifies the payment, lets the origin answer, and settles only if the origin returned 2xx. There is no Lambda@Edge and no origin code. The module does not create or own a distribution: attach the web ACL to your own with `web_acl_id`.

This is the WAF-native counterpart of [`ql4b/x402-edge/aws`](https://registry.terraform.io/modules/ql4b/x402-edge/aws/latest), which implements the same flow in Lambda@Edge. See [Choosing between the two](#choosing-between-the-two).

## Usage

```hcl
provider "aws" {
  alias  = "us_east_1"
  region = "us-east-1"
}

module "x402_waf" {
  source = "ql4b/x402-waf/aws"
  # pin to a released version

  providers = { aws = aws.us_east_1 }

  payment_networks = [{
    chain          = "BASE_SEPOLIA" # test USDC; use BASE for real payments
    wallet_address = "0xYourReceivingWallet"
    price          = "0.001"
  }]

  rules = {
    ai-bots-premium = {
      priority         = 10
      price_multiplier = 3
      path_prefix      = "/premium/"
      bot_label        = "awswaf:managed:aws:bot-control:bot:category:ai"
    }
    other-bots-premium = {
      priority    = 20
      path_prefix = "/premium/"
      bot_label   = "awswaf:managed:aws:bot-control:bot:" # namespace: any bot
    }
  }

  namespace = "myorg"
  name      = "paywall"
}

resource "aws_cloudfront_distribution" "this" {
  web_acl_id = module.x402_waf.web_acl_arn
  # ...
}
```

## Requirements

- Terraform `>= 1.4`
- AWS provider `>= 6.69.0` (first release with the `monetize` action and `monetization_config`)
- The module's AWS provider must be in **us-east-1** (CLOUDFRONT scope); the plan fails otherwise
- A CloudFront distribution to attach the web ACL to

## Behavior to know before you use it

- **Test first.** `currency_mode` is derived from the chains: `BASE_SEPOLIA` / `SOLANA_DEVNET` give `TEST`, `BASE` / `SOLANA` give `REAL`. Mixing them is rejected. AWS recommends validating policy in test mode, because bot classification is probabilistic. The revenue dashboard defaults to mainnet; switch its environment to `Test` to see test payments.
- **Humans are blocked by a bare monetize rule.** A browser cannot complete a 402. Combine `monetize` with a `bot_label` so only traffic Bot Control identifies as automated is charged, or use it only on machine-only paths.
- **Rules terminate.** `monetize`, `allow` and `block` stop evaluation. Put the most specific tier at the lowest `priority`. Priority 0 is Bot Control.
- **Label vs namespace.** A `bot_label` ending in `:` matches with NAMESPACE scope, so every label under it (`awswaf:managed:aws:bot-control:bot:` = any bot). Otherwise it matches with LABEL scope, which needs a full label name such as `...:bot:category:ai` or `...:bot:verified`.
- **Labels are not validated.** `bot_label` accepts any `awswaf:` key. Check the keys against labels you observe in WAF logs or the AI activity dashboard; a typo matches nothing and silently never charges.
- **Pricing.** One base `price` per network (minimum `0.001` USDC), scaled per rule by `price_multiplier` (1-100). Bot Control is billed separately from WAF base pricing.
- **Latency.** AWS documents several extra seconds on requests that complete a payment.
- **Facilitator is fixed.** Settlement runs through the Coinbase CDP x402 facilitator operated by AWS WAF.
- **Not covered.** Connected-account (Stripe) settlement is not exposed by the provider schema this module targets. The CloudFront distribution and the log destination itself are yours to create.
- **Logging is opt-in.** Set `log_destination_arn` to see which Bot Control labels your traffic carries before you price on them. `payment-signature`, `authorization` and `cookie` are always redacted.

## Choosing between the two

| | `x402-waf` (this module) | `x402-edge` |
|---|---|---|
| Runs in | AWS WAF | Lambda@Edge |
| Pricing | base price × per-rule multiplier, selectable by Bot Control label | per-route price |
| Facilitator | CDP, operated by WAF | your choice (PayAI, x402.org, CDP) |
| Chains | Base, Solana | EVM `exact` |
| Discovery metadata (e.g. Bazaar) | not exposed | per-route |
| Knows who the client is | yes, through Bot Control labels | no, only the payment |

Cover each path with one of them, not both. A request paid at WAF would reach the edge functions for the same route and be asked to pay again. That interaction has not been tested.

<!-- BEGIN_TF_DOCS -->
## Requirements

| Name | Version |
| ---- | ------- |
| <a name="requirement_terraform"></a> [terraform](#requirement\_terraform) | >= 1.4 |
| <a name="requirement_aws"></a> [aws](#requirement\_aws) | >= 6.69.0 |

## Providers

| Name | Version |
| ---- | ------- |
| <a name="provider_aws"></a> [aws](#provider\_aws) | 6.74.0 |
| <a name="provider_terraform"></a> [terraform](#provider\_terraform) | n/a |

## Modules

| Name | Source | Version |
| ---- | ------ | ------- |
| <a name="module_this"></a> [this](#module\_this) | cloudposse/label/null | 0.25.0 |

## Resources

| Name | Type |
| ---- | ---- |
| [aws_wafv2_web_acl.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/wafv2_web_acl) | resource |
| [aws_wafv2_web_acl_logging_configuration.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/wafv2_web_acl_logging_configuration) | resource |
| [terraform_data.region_guard](https://registry.terraform.io/providers/hashicorp/terraform/latest/docs/resources/data) | resource |
| [aws_region.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/region) | data source |

## Inputs

| Name | Description | Type | Default | Required |
| ---- | ----------- | ---- | ------- | :------: |
| <a name="input_payment_networks"></a> [payment\_networks](#input\_payment\_networks) | Networks that receive payments, one or two entries. `chain` is one of<br/>`BASE`, `SOLANA` (real USDC) or `BASE_SEPOLIA`, `SOLANA_DEVNET` (test<br/>USDC). `wallet_address` is the payee on that chain. `price` is the base<br/>price per request in USDC as a decimal string with at most 3 decimals<br/>(minimum `0.001`); a rule's `price_multiplier` scales it.<br/><br/>All entries must be real or all test: the web ACL has a single currency<br/>mode, derived from the chains. Settlement runs through the Coinbase CDP<br/>x402 facilitator, which AWS WAF operates; it is not configurable. | <pre>list(object({<br/>    chain          = string<br/>    wallet_address = string<br/>    price          = optional(string, "0.001")<br/>  }))</pre> | n/a | yes |
| <a name="input_additional_tag_map"></a> [additional\_tag\_map](#input\_additional\_tag\_map) | Additional key-value pairs to add to each map in `tags_as_list_of_maps`. Not added to `tags` or `id`.<br/>This is for some rare cases where resources want additional configuration of tags<br/>and therefore take a list of maps with tag key, value, and additional configuration. | `map(string)` | `{}` | no |
| <a name="input_attributes"></a> [attributes](#input\_attributes) | ID element. Additional attributes (e.g. `workers` or `cluster`) to add to `id`,<br/>in the order they appear in the list. New attributes are appended to the<br/>end of the list. The elements of the list are joined by the `delimiter`<br/>and treated as a single ID element. | `list(string)` | `[]` | no |
| <a name="input_bot_control"></a> [bot\_control](#input\_bot\_control) | AWS Managed Rules Bot Control, added at priority 0 with every rule set to Count so it<br/>only applies labels that `rules[*].bot_label` can match. `inspection_level`<br/>is `COMMON` or `TARGETED`. Bot Control is billed separately from WAF base<br/>pricing; see https://aws.amazon.com/waf/pricing/. Set `enabled = false`<br/>only when every rule matches on `path_prefix` alone. | <pre>object({<br/>    enabled          = optional(bool, true)<br/>    inspection_level = optional(string, "COMMON")<br/>  })</pre> | `{}` | no |
| <a name="input_context"></a> [context](#input\_context) | Single object for setting entire context at once.<br/>See description of individual variables for details.<br/>Leave string and numeric variables as `null` to use default value.<br/>Individual variable settings (non-null) override settings in context object,<br/>except for attributes, tags, and additional\_tag\_map, which are merged. | `any` | <pre>{<br/>  "additional_tag_map": {},<br/>  "attributes": [],<br/>  "delimiter": null,<br/>  "descriptor_formats": {},<br/>  "enabled": true,<br/>  "environment": null,<br/>  "id_length_limit": null,<br/>  "label_key_case": null,<br/>  "label_order": [],<br/>  "label_value_case": null,<br/>  "labels_as_tags": [<br/>    "unset"<br/>  ],<br/>  "name": null,<br/>  "namespace": null,<br/>  "regex_replace_chars": null,<br/>  "stage": null,<br/>  "tags": {},<br/>  "tenant": null<br/>}</pre> | no |
| <a name="input_default_action"></a> [default\_action](#input\_default\_action) | Action for requests that match no rule: `allow` (humans and unmatched traffic stay free) or `block`. | `string` | `"allow"` | no |
| <a name="input_delimiter"></a> [delimiter](#input\_delimiter) | Delimiter to be used between ID elements.<br/>Defaults to `-` (hyphen). Set to `""` to use no delimiter at all. | `string` | `null` | no |
| <a name="input_descriptor_formats"></a> [descriptor\_formats](#input\_descriptor\_formats) | Describe additional descriptors to be output in the `descriptors` output map.<br/>Map of maps. Keys are names of descriptors. Values are maps of the form<br/>`{<br/>   format = string<br/>   labels = list(string)<br/>}`<br/>(Type is `any` so the map values can later be enhanced to provide additional options.)<br/>`format` is a Terraform format string to be passed to the `format()` function.<br/>`labels` is a list of labels, in order, to pass to `format()` function.<br/>Label values will be normalized before being passed to `format()` so they will be<br/>identical to how they appear in `id`.<br/>Default is `{}` (`descriptors` output will be empty). | `any` | `{}` | no |
| <a name="input_enabled"></a> [enabled](#input\_enabled) | Set to false to prevent the module from creating any resources | `bool` | `null` | no |
| <a name="input_environment"></a> [environment](#input\_environment) | ID element. Usually used for region e.g. 'uw2', 'us-west-2', OR role 'prod', 'staging', 'dev', 'UAT' | `string` | `null` | no |
| <a name="input_id_length_limit"></a> [id\_length\_limit](#input\_id\_length\_limit) | Limit `id` to this many characters (minimum 6).<br/>Set to `0` for unlimited length.<br/>Set to `null` for keep the existing setting, which defaults to `0`.<br/>Does not affect `id_full`. | `number` | `null` | no |
| <a name="input_label_key_case"></a> [label\_key\_case](#input\_label\_key\_case) | Controls the letter case of the `tags` keys (label names) for tags generated by this module.<br/>Does not affect keys of tags passed in via the `tags` input.<br/>Possible values: `lower`, `title`, `upper`.<br/>Default value: `title`. | `string` | `null` | no |
| <a name="input_label_order"></a> [label\_order](#input\_label\_order) | The order in which the labels (ID elements) appear in the `id`.<br/>Defaults to ["namespace", "environment", "stage", "name", "attributes"].<br/>You can omit any of the 6 labels ("tenant" is the 6th), but at least one must be present. | `list(string)` | `null` | no |
| <a name="input_label_value_case"></a> [label\_value\_case](#input\_label\_value\_case) | Controls the letter case of ID elements (labels) as included in `id`,<br/>set as tag values, and output by this module individually.<br/>Does not affect values of tags passed in via the `tags` input.<br/>Possible values: `lower`, `title`, `upper` and `none` (no transformation).<br/>Set this to `title` and set `delimiter` to `""` to yield Pascal Case IDs.<br/>Default value: `lower`. | `string` | `null` | no |
| <a name="input_labels_as_tags"></a> [labels\_as\_tags](#input\_labels\_as\_tags) | Set of labels (ID elements) to include as tags in the `tags` output.<br/>Default is to include all labels.<br/>Tags with empty values will not be included in the `tags` output.<br/>Set to `[]` to suppress all generated tags.<br/>**Notes:**<br/>  The value of the `name` tag, if included, will be the `id`, not the `name`.<br/>  Unlike other `null-label` inputs, the initial setting of `labels_as_tags` cannot be<br/>  changed in later chained modules. Attempts to change it will be silently ignored. | `set(string)` | <pre>[<br/>  "default"<br/>]</pre> | no |
| <a name="input_log_destination_arn"></a> [log\_destination\_arn](#input\_log\_destination\_arn) | ARN of a WAF log destination: a CloudWatch Logs log group whose name starts<br/>with `aws-waf-logs-`, an S3 bucket whose name starts with `aws-waf-logs-`,<br/>or a Firehose stream whose name starts with `aws-waf-logs-`. Logs are how<br/>you see which Bot Control labels your traffic actually carries before<br/>pricing on them. The `payment-signature`, `authorization` and `cookie`<br/>headers are always redacted. Leave null to disable logging. | `string` | `null` | no |
| <a name="input_name"></a> [name](#input\_name) | ID element. Usually the component or solution name, e.g. 'app' or 'jenkins'.<br/>This is the only ID element not also included as a `tag`.<br/>The "name" tag is set to the full `id` string. There is no tag with the value of the `name` input. | `string` | `null` | no |
| <a name="input_namespace"></a> [namespace](#input\_namespace) | ID element. Usually an abbreviation of your organization name, e.g. 'eg' or 'cp', to help ensure generated IDs are globally unique | `string` | `null` | no |
| <a name="input_regex_replace_chars"></a> [regex\_replace\_chars](#input\_regex\_replace\_chars) | Terraform regular expression (regex) string.<br/>Characters matching the regex will be removed from the ID elements.<br/>If not set, `"/[^a-zA-Z0-9-]/"` is used to remove all characters other than hyphens, letters and digits. | `string` | `null` | no |
| <a name="input_rules"></a> [rules](#input\_rules) | Pricing and access rules, keyed by rule name. WAF evaluates rules by<br/>ascending `priority` and `monetize`, `allow` and `block` terminate, so put<br/>the most specific tier first.<br/><br/>- `priority`: unique, >= 1 (0 is the Bot Control rule group).<br/>- `action`: `monetize` (default), `allow`, `block` or `count`.<br/>- `price_multiplier`: whole number 1-100 applied to the base price; only<br/>  used by `monetize`.<br/>- `path_prefix`: match request paths starting with this (e.g. `/api/`).<br/>- `bot_label`: match a Bot Control label. A key ending in a label name<br/>  matches that label (`awswaf:managed:aws:bot-control:bot:category:ai`);<br/>  a key ending in `:` matches every label in that namespace<br/>  (`awswaf:managed:aws:bot-control:bot:` for any bot). Requires<br/>  `bot_control.enabled`.<br/><br/>A rule needs `path_prefix`, `bot_label` or both (both must match).<br/><br/>Monetize only traffic that is identified as automated: a human browser<br/>cannot complete a 402 and would be blocked. Pair `monetize` rules with a<br/>`bot_label` unless the path is machine-only. | <pre>map(object({<br/>    priority         = number<br/>    action           = optional(string, "monetize")<br/>    price_multiplier = optional(number, 1)<br/>    path_prefix      = optional(string)<br/>    bot_label        = optional(string)<br/>  }))</pre> | `{}` | no |
| <a name="input_stage"></a> [stage](#input\_stage) | ID element. Usually used to indicate role, e.g. 'prod', 'staging', 'source', 'build', 'test', 'deploy', 'release' | `string` | `null` | no |
| <a name="input_tags"></a> [tags](#input\_tags) | Additional tags (e.g. `{'BusinessUnit': 'XYZ'}`).<br/>Neither the tag keys nor the tag values will be modified by this module. | `map(string)` | `{}` | no |
| <a name="input_tenant"></a> [tenant](#input\_tenant) | ID element \_(Rarely used, not included by default)\_. A customer identifier, indicating who this instance of a resource is for | `string` | `null` | no |

## Outputs

| Name | Description |
| ---- | ----------- |
| <a name="output_currency_mode"></a> [currency\_mode](#output\_currency\_mode) | `TEST` or `REAL`, derived from payment\_networks. Switch the WAF revenue dashboard environment to match. |
| <a name="output_rule_names"></a> [rule\_names](#output\_rule\_names) | Names of the rules in evaluation order: `bot-control` first when enabled, then the configured rules by ascending priority. |
| <a name="output_web_acl_arn"></a> [web\_acl\_arn](#output\_web\_acl\_arn) | ARN of the web ACL. Set it as `web_acl_id` on your aws\_cloudfront\_distribution (CloudFront takes the ARN for WAFv2). |
| <a name="output_web_acl_id"></a> [web\_acl\_id](#output\_web\_acl\_id) | ID of the web ACL. |
| <a name="output_web_acl_name"></a> [web\_acl\_name](#output\_web\_acl\_name) | Name of the web ACL (module.this.id). |
<!-- END_TF_DOCS -->
