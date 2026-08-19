# Coverage analysis: GoldenWidget

> Generated from the v1 coverage analysis. Coverage movement and semantic test execution are separate verdict dimensions. Cobertura aggregates do not identify a branch direction or attribute movement to a test or outcome.

## Result

- Coverage verdict: **MET**
- Run: `golden-run`
- Source verification: `matched`; line numbers verified = `true`
- Baseline digest matches: `true`
- After digest matches: `true`

### Coverage target counts

- Total: 6
- MET: 1
- NOT_MET: 0
- INCONCLUSIVE: 0
- NOT_APPLICABLE: 5

### Semantic verification counts

- Total: 11
- Bound and passed: 3
- Bound failed: 0
- Unverified: 8

## Exact target observations

| Target | Locator | Kind | Dispositions | Baseline | After | Delta covered/total | Expected | Verdict |
|---|---|---|---|---|---|---:|---|---|
| `CT-BOILER` | `REPO-MAIN:src/Widget.cs:60` | `boilerplate` | `DEFER` | hits=1; 2/2 | hits=2; 2/2 | +0/+0 | — | **NOT_APPLICABLE** |
| `CT-DECISION` | `REPO-MAIN:src/Widget.cs:10` | `decision` | `MOVE` | hits=1; 1/2 | hits=2; 2/2 | +1/+0 | 1/2 → 2/2 | **MET** |
| `CT-ERROR` | `REPO-MAIN:src/Widget.cs:20` | `error-handler` | `LOCK` | hits=2; 1/2 | hits=3; 2/2 | +1/+0 | — | **NOT_APPLICABLE** |
| `CT-MIXED` | `REPO-MAIN:src/Widget.cs:40` | `mixed` | `DEFER` | hits=1; 1/3 | hits=2; 2/3 | +1/+0 | — | **NOT_APPLICABLE** |
| `CT-NOISE` | `REPO-MAIN:src/Widget.cs:30` | `exception-edge` | `DEFER` | hits=0; 0/4 | hits=1; 1/4 | +1/+0 | — | **NOT_APPLICABLE** |
| `CT-UNCLASSIFIED` | `REPO-MAIN:src/Widget.cs:50` | `unclassified` | `DEFER` | hits=1; 1/2 | hits=1; 1/2 | +0/+0 | — | **NOT_APPLICABLE** |

## Semantic outcomes

| Outcome | Scenario/status | Entry point | Disposition/label | Targets | Coverage | Semantic verification |
|---|---|---|---|---|---|---|
| `OUT-BOILER` | `SCN-BOILER` / `RATIFIED` | `Widget.Entry60` | `DEFER` / — | `CT-BOILER` | **NOT_APPLICABLE** | **unverified** |
| `OUT-BUG` | `SCN-BUG` / `BUG` | `Widget.Entry50` | `DEFER` / — | `CT-UNCLASSIFIED` | **NOT_APPLICABLE** | **unverified** |
| `OUT-LOCK` | `SCN-LOCK` / `RATIFIED` | `Widget.Entry20` | `LOCK` / [spec] | `CT-ERROR` | **NOT_APPLICABLE** | **bound-and-passed** |
| `OUT-MIXED` | `SCN-MIXED` / `CONFIRM-OBSERVED` | `Widget.Entry40` | `DEFER` / — | `CT-MIXED` | **NOT_APPLICABLE** | **unverified** |
| `OUT-MOVE-CHAR` | `SCN-MOVE-CHAR` / `CONFIRM-OBSERVED` | `Widget.Entry10` | `MOVE` / [characterization] | `CT-DECISION` | **MET** | **bound-and-passed** |
| `OUT-MOVE-SPEC` | `SCN-MOVE-SPEC` / `RATIFIED` | `Widget.Entry10` | `MOVE` / [spec] | `CT-DECISION` | **MET** | **bound-and-passed** |
| `OUT-NOISE` | `SCN-NOISE` / `RATIFIED` | `Widget.Entry30` | `DEFER` / — | `CT-NOISE` | **NOT_APPLICABLE** | **unverified** |
| `OUT-OPEN` | `SCN-OPEN` / `OPEN` | `Widget.Entry50` | `DEFER` / — | `CT-UNCLASSIFIED` | **NOT_APPLICABLE** | **unverified** |
| `OUT-PROPOSED` | `SCN-PROPOSED` / `PROPOSED` | `Widget.Entry50` | `DEFER` / — | `CT-UNCLASSIFIED` | **NOT_APPLICABLE** | **unverified** |
| `OUT-SEAM` | `SCN-SEAM` / `RATIFIED` | `Widget.Entry50` | `DEFER` / — | `CT-UNCLASSIFIED` | **NOT_APPLICABLE** | **unverified** |
| `OUT-UNCLASSIFIED` | `SCN-UNCLASSIFIED` / `RATIFIED` | `Widget.Entry50` | `DEFER` / — | `CT-UNCLASSIFIED` | **NOT_APPLICABLE** | **unverified** |

## Rates

| Scope | Baseline | After |
|---|---|---|
| Raw lines | 6/9 (66.67%; complete) | 8/9 (88.89%; complete) |
| Raw branches | 7/17 (41.18%; complete) | 12/20 (60.00%; complete) |
| Addressable branches | 2/4 (50.00%; complete) | 4/4 (100.00%; complete) |

Addressable target sets:

- Included decision/error-handler targets: `CT-DECISION`, `CT-ERROR`
- Excluded mixed targets: `CT-MIXED`
- Excluded unclassified targets: `CT-UNCLASSIFIED`

## Denominator changes

- Status: `complete`
- Line denominator delta: +0
- Branch denominator delta: +3

### Added contributors

| Locator | Lines | Branches |
|---|---:|---:|
| `REPO-MAIN:src/Widget.cs:80` | 0/1 | 0/2 |

### Removed contributors

| Locator | Lines | Branches |
|---|---:|---:|
| `REPO-MAIN:src/Widget.cs:70` | 0/1 | 0/0 |

### Changed-denominator contributors

| Locator | Baseline lines/branches | After lines/branches |
|---|---:|---:|
| `REPO-MAIN:src/Widget.cs:90` | 1/1; 1/2 | 1/1; 2/3 |

## Deferred outcomes

- Total: 8
- By reason: `unanswered`=2, `bug`=1, `seam`=1, `unreachable`=1, `boilerplate`=1, `compiler-noise`=2

| Outcome | Reason |
|---|---|
| `OUT-BOILER` | `boilerplate` |
| `OUT-BUG` | `bug` |
| `OUT-MIXED` | `compiler-noise` |
| `OUT-NOISE` | `compiler-noise` |
| `OUT-OPEN` | `unanswered` |
| `OUT-PROPOSED` | `unanswered` |
| `OUT-SEAM` | `seam` |
| `OUT-UNCLASSIFIED` | `unreachable` |

## Compiler-noise summary

- Pure exception-edge targets: `CT-NOISE`
- Mixed targets containing exception edges: `CT-MIXED`
- Explicitly deferred outcomes: `OUT-MIXED`, `OUT-NOISE`
- Baseline pure-noise branches: 0/4 (0.00%; complete)
- After pure-noise branches: 1/4 (25.00%; complete)

## Diagnostics

_None._
