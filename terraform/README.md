# Terraform: the app server

Two stacks, applied in this order (run on your PC with AWS credentials):

1. `terraform/eip`  - the fixed public IP. Apply once; destroy only when the project is over.
2. `terraform/`     - the app server, its security group and key pair. Safe to destroy/re-apply;
                      the IP from step 1 is re-attached automatically.

```
cd terraform/eip && terraform init && terraform apply
cd .. && cp terraform.tfvars.example terraform.tfvars   # fill in the public key
terraform init && terraform plan -out tfplan && terraform apply tfplan
```
State files and terraform.tfvars are git-ignored. Keep them on your PC.
