#!/usr/bin/env bash
# Deploy một image lên một ECS service rồi chờ kết quả. Dùng trong workflow "Deploy ECS".
#   ecs-deploy.sh <cluster> <service> <image>
# Lấy task definition mới nhất (giữ nguyên cấu hình do Terraform đặt), chỉ thay image.
# Thoát khác 0 nếu bản mới không lên được; khi đó ECS tự quay về bản trước (circuit breaker).
set -euo pipefail

cluster=$1 service=$2 image=$3
timeout=${DEPLOY_TIMEOUT:-1500}
interval=${DEPLOY_INTERVAL:-15}

current=$(aws ecs describe-services --cluster "$cluster" --services "$service" \
  --query 'services[0].taskDefinition' --output text)
if [ -z "$current" ] || [ "$current" = None ]; then
  echo "::error::Không thấy service $service trong cluster $cluster, đã terraform apply chưa?"
  exit 1
fi
family=${current##*/}
family=${family%:*}

spec=$(aws ecs describe-task-definition --task-definition "$family" --query taskDefinition --output json |
  jq --arg name "$service" --arg image "$image" '
    if any(.containerDefinitions[]; .name == $name) then . else error("không có container \($name)") end
    | (.containerDefinitions[] | select(.name == $name)).image = $image
    | del(.taskDefinitionArn, .revision, .status, .requiresAttributes, .compatibilities,
          .registeredAt, .registeredBy, .deregisteredAt)')
new=$(aws ecs register-task-definition --cli-input-json "$spec" \
  --query 'taskDefinition.taskDefinitionArn' --output text)

echo "$service: ${current##*/} → ${new##*/} ($image)"
aws ecs update-service --cluster "$cluster" --service "$service" --task-definition "$new" > /dev/null

# Không dùng "aws ecs wait services-stable": sau khi ECS tự rollback, lệnh đó vẫn báo thành công
deadline=$((SECONDS + timeout))
state=""
while [ "$SECONDS" -lt "$deadline" ]; do
  info=$(aws ecs describe-services --cluster "$cluster" --services "$service" --output json)
  read -r state running desired < <(jq -r --arg td "$new" '
    [.services[0].deployments[] | select(.taskDefinition == $td)][0]
    | "\(.rolloutState // "GONE") \(.runningCount // 0) \(.desiredCount // 0)"' <<< "$info")
  echo "  $state, task $running/$desired"
  case $state in
    COMPLETED) exit 0 ;;
    FAILED | GONE) break ;;
  esac
  sleep "$interval"
done

echo "::error::$service không lên được bản mới (trạng thái: $state). Sự kiện gần nhất:"
jq -r '.services[0].events[:10][] | "  \(.createdAt) \(.message)"' <<< "$info"
exit 1
