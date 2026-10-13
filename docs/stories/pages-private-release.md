# Pages private TestFlight preview — 1.1 (130)

Scott authorized an update on October 13 and selected delivery only to himself for a
quick look. This candidate includes the approved original “One man. Both hits.”
grouped at-bat renderer, capability 6. The story is a dated six-game snapshot through
October 12: Andy Pages 2 hits in 3 at-bats; other Dodgers 0 hits in 23 at-bats with
runners in scoring position. Hitless at-bats are not outs or plate appearances.

## Phone checklist

1. Install **1.1 (130)** in TestFlight. The normal new-story card has Play/Dismiss
   and no chart before Play. Pages has a new stable ID, so a saved Griffin choice
   does not suppress this story.
2. Tap Play. The original 3/23 tile groups, permanent denominators and blue H tiles
   reveal the exact 2/26 total. Replay restarts. Sources gives counts and provenance.
   Completed playback or Dismiss returns to Postseason.
3. Force-close and reopen: an acknowledged Pages card does not repeat. A card
   dismissed before Play is acknowledged too; existing saved choices remain saved.
4. Open Stories for manual Pages replay. **Test opening flow · private QA** provides
   a repeatable demo notice → hook → Play/Dismiss check without clearing normal
   acknowledgements or changing update reminders.
5. Test Reduce Motion and larger text. The final state is immediate with reduced
   motion; larger tiles scroll horizontally and denominators remain readable.

## Private content and audience

The reviewed payload is bundled in `featured-preview.json`, using the established
private-preview envelope and explicit `qaOpeningReplay` flag. Its normal opening
window ends **October 14, 00:00 UTC**; manual reading and explicit QA remain available
from Stories afterward. The dated statistical snapshot is preserved. No public
catalog, featured pointer, release-reminder target or generated feed is changed.
The externally distributed target stays **1.1 (129), capability 5**.

Only the existing sole-member **Hub Ball Internal** group is authorized. Verify
Scott's membership, automatic access, exact processed Apple build and exclusion
from every external group in the release receipt. Do not submit external review,
assign Family, broaden testers or change the update-reminder target. A later
external release needs separate authorization.

Historical Griffin screening/expiry regressions use a dedicated test fixture so
changing the private preview does not discard their coverage. The release comes
from canonical main and includes the latest production history. Signing/export
keeps `testFlightInternalTestingOnly: false` for a possible later authorized
promotion; this does not itself distribute to external testers.

Availability is established by the Apple receipt, not this candidate document.
Physical installation and playback are for Scott to confirm on his phone.
