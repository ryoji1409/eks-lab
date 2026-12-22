output "trail_arn" {
  description = "CloudTrail の証跡の ARN"
  value       = aws_cloudtrail.this.arn
}

output "cloudtrail_bucket" {
  description = "CloudTrail のログを保存する S3 バケット"
  value       = aws_s3_bucket.cloudtrail.id
}
