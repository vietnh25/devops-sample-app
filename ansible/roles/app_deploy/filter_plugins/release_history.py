"""Filter đọc history.log của app_deploy.

Mỗi dòng: <thời gian UTC> <release id> <deploy|rollback|auto-rollback> <ok|failed|rolledback>
"""


def _rows(history):
    for line in (history or "").splitlines():
        parts = line.split()
        if len(parts) >= 4:
            yield parts[1], parts[2], parts[3]


def previous_good(history, current=""):
    """Bản chạy tốt gần nhất, khác bản hiện tại, chưa bị rollback khỏi (sau lần ok cuối của nó)."""
    good, bad = [], set()
    for rid, _action, result in _rows(history):
        if result == "ok":
            bad.discard(rid)
            good.append(rid)
        elif result == "rolledback":
            bad.add(rid)
    for rid in reversed(good):
        if rid != current and rid not in bad:
            return rid
    return ""


def older_than(history, a, b):
    """True nếu release a được deploy lần đầu trước release b (tức là lùi về bản cũ hơn)."""
    first = {}
    for n, (rid, action, _result) in enumerate(_rows(history)):
        if action == "deploy" and rid not in first:
            first[rid] = n
    return a in first and b in first and first[a] < first[b]


def resolve_release(want, releases):
    """Cho phép gõ SHA ngắn: trả về release duy nhất bắt đầu bằng want, không thì giữ nguyên."""
    if not want or want in releases:
        return want
    matches = [r for r in releases if r.startswith(want)]
    return matches[0] if len(matches) == 1 else want


class FilterModule:
    def filters(self):
        return {
            "previous_good": previous_good,
            "older_than": older_than,
            "resolve_release": resolve_release,
        }
