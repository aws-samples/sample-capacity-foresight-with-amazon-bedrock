#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Run the workflow once against synthetic resources. No real resources are read or changed.
# The demo still calls Amazon Bedrock and sends real emails to the subscribed address.
set -euo pipefail

STACK_NAME="${STACK_NAME:-capacity-foresight}"
REGION="${AWS_REGION:-${AWS_DEFAULT_REGION:-}}"
: "${REGION:?Set AWS_REGION}"

SM_ARN="$(aws cloudformation describe-stacks --region "$REGION" --stack-name "$STACK_NAME" \
  --query "Stacks[0].Outputs[?OutputKey=='StateMachineArn'].OutputValue" --output text)"

TOPIC_ARN="$(aws cloudformation describe-stacks --region "$REGION" --stack-name "$STACK_NAME" \
  --query "Stacks[0].Outputs[?OutputKey=='NotificationTopicArn'].OutputValue" --output text)"

# An alert sent before a subscription is confirmed is not delivered, and the finding is then
# suppressed for SuppressionDays. Stop until every subscription to the alert topic is confirmed.
SUBS="$(aws sns list-subscriptions-by-topic --region "$REGION" --topic-arn "$TOPIC_ARN" \
  --query "Subscriptions[].SubscriptionArn" --output text)"
if [[ -z "$SUBS" || "$SUBS" == "None" ]]; then
  echo "The alert topic has no subscriptions, so demo alerts would not be delivered." >&2
  echo "Subscribe an email address to the topic, confirm it, then run this script again." >&2
  exit 1
fi
for arn in $SUBS; do
  pending=true
  if [[ "$arn" == arn:* ]]; then
    pending="$(aws sns get-subscription-attributes --region "$REGION" --subscription-arn "$arn" \
      --query "Attributes.PendingConfirmation" --output text)"
  fi
  if [[ "$pending" != "false" ]]; then
    echo "A subscription to the alert topic is still pending confirmation." >&2
    echo "Confirm it from the email that Amazon SNS sent, then run this script again." >&2
    exit 1
  fi
done

EXEC_ARN="$(aws stepfunctions start-execution --region "$REGION" --state-machine-arn "$SM_ARN" \
  --input '{"demo": true}' --query executionArn --output text)"
echo "Started $EXEC_ARN"

while :; do
  STATUS="$(aws stepfunctions describe-execution --region "$REGION" --execution-arn "$EXEC_ARN" \
    --query status --output text)"
  [[ "$STATUS" == "RUNNING" ]] || break
  sleep 3
done
echo "Execution finished: $STATUS"
[[ "$STATUS" == "SUCCEEDED" ]] || exit 1
echo "Expect two emails (demo-rds-orders storage, demo-ec2-web CPU) and new rows in the dashboard datasets."
echo "Re-running within the suppression window sends no duplicate emails."
