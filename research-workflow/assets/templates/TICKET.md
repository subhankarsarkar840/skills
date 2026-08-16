# __UNIT_ID__ — __TITLE__

**Track:** __TRACK_ID__  
**Origin:** __SOURCE_PATH_OR_PROMPT__  
**Parent unit:** __PARENT_UNIT_ID_OR_NONE__  
**Created:** __TIMESTAMP__

## Task

> The researcher writes one paragraph describing what should exist when this unit ends.

__TASK__

## Why this unit is worth running

Point at the row it serves in the profile's `paper_critical_path`. When that field is
`null`, point at the master plan section, the track's phase in `RESULTS_CONSOLIDATED.md`,
or the researcher's prompt instead.

__CLAIM_OR_DELIVERABLE_POINTER__

## Out of scope

- __EXCLUDED_ITEM__
- __EXCLUDED_ITEM__

## Definition of done

- [ ] The approved contract is frozen and hashed.
- [ ] Every review the researcher invoked has no unresolved blocking finding.
- [ ] The named wrong-behavior check has compute-node evidence.
- [ ] Every submitted cell has exact provenance and a terminal classification.
- [ ] The researcher confirms `DECISION.md` and the canonical record is final.

## Wrong-behavior check

**Test:** `__TEST_PATH__::__TEST_NAME__`  
**Wrong behavior it detects:** __FAILURE__  
**Why the pre-change or deliberately broken path fails:** __RATIONALE__

## Implementer boundaries

**Allowed paths:** __PATHS__  
**Stop condition:** `RUN_READY` or a specific blocker
