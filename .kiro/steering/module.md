# terraform-aws-x402-waf — maintainer steering

Usage, inputs and consumer-facing constraints live in `README.md`. This file
covers what a change must not break, and how to check it.

## Invariants

- **Provider floor is 6.69.0.** The `monetize` action and `monetization_config`
  arrived there. Do not lower it.
- **us-east-1 only.** CLOUDFRONT scope; guarded by `terraform_data.region_guard`.
- **One currency mode, derived.** `local.currency_mode` comes from the chains;
  `var.payment_networks` rejects mixing test and real chains. Never add a
  separate `currency_mode` input that can disagree with the chains.
- **Bot Control is priority 0, Count only, per rule.** Group `override_action` is `none` and every rule has a `rule_action_override` to Count (`local.bot_control_rules`). A group-level Count would stop at the first Block rule inside the group and lose later labels. When AWS adds rules to the group, add them to the list.
  User rules start at priority 1.
- **Labels are not validated against a list.** Only well-formedness (`awswaf:`
  prefix). Do not hardcode label names in module logic; the examples use only
  `awswaf:managed:aws:bot-control:bot` and `...:bot:category:ai`.
- **Do not claim what is unverified.** Untested: interaction with
  `x402-edge` on the same route, and settlement on CloudFront cache hits.
  Keep the README saying so until tested in TEST mode.
- **Checkov skips need a reason**, inline, as in the examples.

## Local check loop

Same gates as the org reusable workflow:

```bash
terraform fmt -check -recursive
terraform init -backend=false && terraform validate
tflint --init && tflint
terraform test -filter=tests/unit.tftest.hcl
checkov --directory . --framework terraform --quiet --compact --skip-check CKV_TF_1,CKV_AWS_382
```

New behavior gets a `run` in `tests/unit.tftest.hcl` (`command = plan`, mocked
provider). Validation and guard changes get an `expect_failures` run.
