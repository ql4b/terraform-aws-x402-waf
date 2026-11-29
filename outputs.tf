output "web_acl_arn" {
  description = "ARN of the web ACL. Set it as `web_acl_id` on your aws_cloudfront_distribution (CloudFront takes the ARN for WAFv2)."
  value       = aws_wafv2_web_acl.this.arn
}

output "web_acl_id" {
  description = "ID of the web ACL."
  value       = aws_wafv2_web_acl.this.id
}

output "web_acl_name" {
  description = "Name of the web ACL (module.this.id)."
  value       = aws_wafv2_web_acl.this.name
}

output "currency_mode" {
  description = "`TEST` or `REAL`, derived from payment_networks. Switch the WAF revenue dashboard environment to match."
  value       = local.currency_mode
}

output "rule_names" {
  description = "Names of the rules in evaluation order: `bot-control` first when enabled, then the configured rules by ascending priority."
  value = tolist(concat(
    var.bot_control.enabled ? ["bot-control"] : [],
    [for s in sort([for k, r in var.rules : format("%09d|%s", r.priority, k)]) : split("|", s)[1]]
  ))
}
