# pick-slice.jq -- pick_slice, the pick decider's slice of coord/pick.json.
#
# pick-facts.sh writes coord/pick.json, the facts the agent reads at pick, and
# then this slice of the same JSON to coord/pick_slice.json, the input pick's
# decider reads under its 12,000-byte cap. The slice is built from nothing but
# the facts pick-facts.sh wrote on that visit. The full facts give every unit a
# full row whatever its state, and a long-running record is mostly finished
# units whose rows are null and false; the slice drops what the choice can't
# use (references/jev-criteria.md, coordinate/pick-choice).
#
#   done       the tags of the done units, in the facts' order: a unit whose
#              done is true, with no holding covering it, verdict_owed false
#              and rework unset. Pick's rules never act on one, and a
#              dependent's blocked and blocker_landed already carry what it
#              needs from it.
#   units      every other unit, in the facts' order, its fields that are null,
#              false or an empty list left out. blocked_by names its blockers
#              by tag rather than by position, since the positions count the
#              full list, done units included. pick-facts.sh only writes
#              positions inside that list; one outside it (never written)
#              is left as its number rather than dropped.
#              A roadmap unit's `issue` stays when it names one and goes,
#              with the other nulls, when the roadmap records none. A unit
#              that reads `free`, `own` or `done` keeps `claim` and
#              `claim_via`; the rest of its claim fields stay in the facts.
#   held       the units pick may not choose because their issue is held
#              elsewhere: `claim` held, contested or unreadable, raced (this
#              run saw its take crowded twice), or needs-assignment (free, in
#              a repository where the login can't assign issues), done or not
#              collapsed first. Each is {unit, issue, claim, holders,
#              age_hours, silent, claim_via, pr_open}, and claim_reason for an
#              unreadable, raced or needs-assignment one, in the facts' order. The key is absent when
#              none is held, so a slice with no claims is the slice it was.
#   holdings   every holding, with the same fields left out, and its liveness
#              and reason left out as well: the decider reads them through
#              the active count, which a gone worker has already left. The
#              GitHub refresh's fields (branch, pr_state, is_draft, stale,
#              conflict, route) are left out too: the progress table and the
#              off-path route read them from the facts, not the decider. So
#              is session_name, which the table and the report lookup read.
#              The facts' orphans list never reaches the slice either: it is
#              display only.
#   scope, name, host, cap, active, parked, parked_bound, paused_all, pauses,
#   go_aheads, decisions, unpaired
#              as the facts carry them (unpaired, the tags of the roadmap
#              units that record no issue and are never offered, at roadmap
#              scope only); a key the facts lack stays absent. A
#              key added to the facts reaches the decider only once it is
#              named here; pick-facts_test.sh pins the slice's key set.
#
# The facts have no done list of their own, so a slice's done list is carried
# through when it is sliced again: pick_slice of a slice is that slice, which
# is how pick-facts_test.sh holds the decider's fixtures to this shape.
#
# Usage: jq -c -L <scripts dir> 'include "pick-slice"; pick_slice' <pick.json>

# A row without its null, false and empty-list fields.
def pick_slice_compact: with_entries(select(.value != null and .value != false and .value != []));

# Whether the pick slice collapses a unit to its tag.
def pick_slice_done: .done == true and .holding == null and .verdict_owed != true and .rework == null;

# Whether a unit's issue is held elsewhere: pick never offers it.
def pick_slice_held: (.claim // null) | IN("held", "contested", "unreadable", "raced", "needs-assignment");

def pick_slice:
    (.units // []) as $u
    | ((.held // []) + [$u[] | select((pick_slice_done | not) and pick_slice_held)
        | {unit, issue, claim, holders, age_hours, silent, claim_via, pr_open}
          + (if .claim | IN("unreadable", "raced", "needs-assignment") then {claim_reason} else {} end)]) as $held
    | with_entries(select(.key | IN("scope", "name", "host", "cap", "active", "parked", "parked_bound",
                                    "paused_all", "pauses", "go_aheads", "decisions", "unpaired")))
    + {done: ((.done // []) + [$u[] | select(pick_slice_done) | .unit]),
       units: [$u[] | select((pick_slice_done | not) and (pick_slice_held | not))
               | if (.blocked_by | type) == "array"
                 then .blocked_by |= map(if type == "number" and . >= 1 then ($u[. - 1].unit // .) else . end) else . end
               | del(.holders, .pr_open, .last_activity, .age_hours, .silent, .claim_reason)
               | pick_slice_compact],
       holdings: [(.holdings // [])[] | del(.liveness, .reason, .session_name, .branch, .pr_state, .is_draft, .stale, .conflict, .route) | pick_slice_compact]}
    + (if ($held | length) > 0 then {held: $held} else {} end);
