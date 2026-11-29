# basic

A CloudFront distribution in front of httpbin.org with the module's web ACL attached, in `TEST` mode (Base Sepolia).

```bash
terraform init
terraform apply -var wallet_address=0xYourBaseSepoliaWallet
```

Then request the paid URL as a client Bot Control labels as an AI bot. An unpaid request returns `402` with a `PAYMENT-REQUIRED` header; pay it with any x402 client on Base Sepolia. Humans are not charged.

In the WAF console, open the AI revenue dashboard and set the environment to `Test` to see the payments.

This creates a CloudFront distribution and a web ACL with Bot Control, which are billed. Run `terraform destroy` when done.
