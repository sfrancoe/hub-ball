# Approved story visuals

Creative approval and installed renderer support are separate facts. This registry
records Scott's approved reusable styles; it does not authorize publication or a
TestFlight release. As of October 13, 2026, the externally distributed **1.1 (129)**
has renderer capability **5**. Private candidate 1.1 (130) includes capability 6; external distribution remains 129.

| Visual | Contract / minimum capability | Status in installed 129 | Appropriate use |
| --- | --- | --- | --- |
| Guess, reveal and comparison | guess-reveal v1 / 1 | Supported | Genuine question/choices, stats and comparisons; the park passport has stadium-specific semantics. |
| Standard line, step and grouped bars | chart-trajectory v1 / 2 | Supported | Numeric trajectories or clearly labelled categorical counts. Visible legend and axis captions. |
| Sequential trajectory / comparison beats | chart-trajectory v1 / 3 | Supported | Ordered series and factual comparisons using the bounded sequencing options. |
| Nine-inning out grid | inning-out-grid v1 / 4 | Supported | Exactly 27 chronological outs; strikeout/other results. Never repurpose for at-bats. |
| Screening-room annual chart | chart-trajectory v1 with presentation / 5 | Supported | Annual line/bar data with the existing finite presentation. Categorical stories need the standard layout because this variant says “Annual” in accessibility and omits a visible series legend/x caption. |
| **Grouped at-bat tiles** | **grouped-unit-grid v1 / 6** | **Approved; implemented in private candidate 130; unsupported in 129** | Aggregate hitters/groups: one tile per at-bat, highlighted hits and explicitly labelled hitless at-bats. |

## Grouped at-bat tiles: selected design

Scott approved the original **“One man. Both hits.”** visual on October 13. The
selected source is the owner-private gallery's `pages-two-of-twenty-six` story.
It shows Andy Pages above the other Dodgers: **3 tiles (2 hits, 1 hitless AB)**,
then **23 tiles (0 hits, 23 hitless AB)** in rows **8/8/7**. Statistics cover six
postseason games through October 12. RISP means a runner on second or third.
Grouping is by hitter/outcome, not chronological game order. A hitless AB is not
labelled an out; an at-bat is not a plate appearance.

Native-owned normal geometry follows the approved **620×585** reference:
57×57 tiles, radius 8, eight columns, blue `#63BCFF` hits, `#50617B` hitless tiles,
white group labels and permanent 3/23 denominators. Empty outlines during the
first second; other Dodgers fill from 1–5.3s, Pages from 5.5–8s, payoff at 8s,
nominal duration 10s. Replay resets; Reduce Motion shows the final state. Larger
accessibility text enlarges tiles with horizontal scrolling and wrapped group
labels/totals. VoiceOver names grouped tiles and hitless at-bats, not events/outs.

Exact copy: “One man. Both hits.” / “26 at-bats with runners in scoring position.
Two hits. Both by Andy Pages.” / “Pages: 2 for 3. Everyone else: 0 for 23.”
Source: [MLB's Game 2 report](https://www.mlb.com/dodgers/news/dodgers-lose-nlcs-game-2-2026).

## Reuse and release boundary

The finite JSON contract permits 1–6 labelled groups, at most 120 total at-bats,
integer hits within each group's denominator, bounded non-overlapping reveal
intervals, a bounded final payoff and attributed sources. Counts determine tiles;
geometry/palette/glyphs are compiled native code. It accepts no scripts, formulas,
arbitrary assets, or web-story URLs. Later stories using this same capability can
be remote JSON updates after the next planned bootstrap is installed.

The new style does **not** run on installed129. Its entries require minimum
capability6 and any future featured pointer must gate the actual newly verified
release build. The Scott-only build bundles tiles; it does not publish live story pointers.
Do not publish the discarded bar adaptation. Do not relabel an old renderer to evade compatibility checks. Keep
the normal update-first, hook-only Dismiss/Play, pinned revision, once-per-story
acknowledgement, bounded/offline cache and manual replay behavior. The snapshot
remains dated; release timing does not authorize rewriting it as current results.

Implementation: `GroupedAtBatStory.swift`, `GroupedAtBatStoryView.swift`, native
document/catalog integration and producer validators. Private fixture:
`HubBallTests/Fixtures/grouped-at-bats.json`. This records the private candidate source. Verify the actual Apple release receipt
before claiming tester availability.


## Compact grouped bars · October14,2026 · capability7

Scott approved the native clean preview at14:39:52UTC ("Yes build it please"). Four bars grow together in two seconds; blue is beforeAugust19, red is August19 onward. Title "Ohtani’s slump", below95mph then95+mph; final labels .297/.210 and .280/.036. Counts and sources move to Details. Exact payload SHA256 `8ee5b3bc6f386944d2cb7cd3f1faef6a3cbe7e3f802faa7ca5172f42126d949f`. Scoped optional `compactBars` preserves earlier renderers. Supporting private binary132 is required; installed130/131 cannot render this style. See [release boundaries](compact-ohtani-private-release.md).


## October 24 consolidated release candidate

Build133 includes the approved compact four-bar renderer (capability7) and its
approved Ohtani title correction without re-featuring the dated story. New
`fact-card` v1 requires capability8. It is static original prose with one Dismiss
action; existing animated stories retain their Play/Dismiss opening. External130
already includes the chronological inning-out-grid and grouped RISP at-bat tiles.
A candidate declaration does not establish Apple approval or tester availability.
