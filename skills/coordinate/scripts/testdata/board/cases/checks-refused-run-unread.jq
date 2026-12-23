# The check rollup is refused, and run 102's jobs listing answers 404, so the
# run is unread (shirabe#2526). The required check `validate`, which only
# that run reports, has no context: it reads UNREAD with no reason of its own,
# and the board is error:board-read on jobs-unread alone.
# expect: error:board-read jobs-unread
# check: .source == "actions" and [.reasons[].code] == ["jobs-unread"] and any(.reasons[]; .code == "jobs-unread" and .run == 102 and .name == "wf-102") and any(.required[]; .name == "validate" and .result == "UNREAD")
include "lib";
del(."jobs-102") | .__rc."jobs-102" = 1 | .__err."jobs-102" = "gh: Not Found (HTTP 404)"
| refuse_rollup
