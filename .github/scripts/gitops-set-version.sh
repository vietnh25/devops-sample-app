#!/usr/bin/env bash
# Ghim một môi trường GitOps vào commit của repo app: chart revision = SHA đầy đủ,
# image tag backend/frontend = 12 ký tự đầu. Chỉ sửa đúng 3 giá trị, giữ nguyên comment.
#   gitops-set-version.sh <thư mục repo manifest> <sha 40 ký tự> <tag> <env>...
# Cần yq v4 (mikefarah), có sẵn trên runner ubuntu-latest.
set -euo pipefail

if [ $# -lt 4 ]; then
  echo "Cách dùng: $0 <manifest-dir> <sha> <tag> <env>..." >&2
  exit 2
fi
dir=$1 sha=$2 tag=$3
shift 3

[[ "$sha" =~ ^[0-9a-f]{40}$ ]] || { echo "SHA không hợp lệ: $sha" >&2; exit 2; }
[[ "$tag" =~ ^[0-9a-f]{7,40}$ ]] || { echo "Tag không hợp lệ: $tag" >&2; exit 2; }

chart_repo='https://github.com/vietnh25/devops-sample-app.git'
if [ -n "${GITHUB_REPOSITORY:-}" ]; then
  chart_repo="${GITHUB_SERVER_URL:-https://github.com}/${GITHUB_REPOSITORY}.git"
fi

for env in "$@"; do
  f="$dir/apps/$env.yaml"
  [ -f "$f" ] || { echo "Không có $f (môi trường $env chưa khai báo trong repo manifest)" >&2; exit 1; }

  # Source chứa chart của repo app (so sánh không phân biệt hoa thường)
  sel=".spec.sources[] | select((.repoURL | downcase) == \"${chart_repo,,}\" and .path != null)"
  n=$(yq "[$sel] | length" "$f")
  [ "$n" = 1 ] || { echo "$f: cần đúng 1 source chart từ $chart_repo, đang có $n" >&2; exit 1; }

  for p in backend.image.tag frontend.image.tag; do
    c=$(yq "[$sel | .helm.parameters[] | select(.name == \"$p\")] | length" "$f")
    [ "$c" = 1 ] || { echo "$f: thiếu helm parameter $p" >&2; exit 1; }
  done

  SHA="$sha" TAG="$tag" yq -i "
    ($sel).targetRevision = strenv(SHA) |
    ($sel | .helm.parameters[] | select(.name == \"backend.image.tag\")).value = strenv(TAG) |
    ($sel | .helm.parameters[] | select(.name == \"frontend.image.tag\")).value = strenv(TAG)
  " "$f"
  echo "$env: chart @ ${sha::12}, image tag $tag"
done
