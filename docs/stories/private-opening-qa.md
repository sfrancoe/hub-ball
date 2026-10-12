# Scott's additional private QA TestFlight — 1.1 (129)

This candidate preserves build 128's approved experience and incorporates current
main, including repository rename PR20, Netlify repair PR21, and already published
maintenance/feed commits. It adds an **explicitly opted-in private QA replay** in
Stories. It does not reset the normal `hubFeaturedAcknowledgedStoryIDs.v1` preference,
alter update snoozes, force a previous story on another user, publish new story data,
change the broad update target or add a schedule. The existing six-hour upkeep
remains scoped to externally authorized 127. Celeris/key/model configuration is
not part of the app or this release.

## Phone checklist

1. Install **1.1 (129)** from TestFlight. If Griffin was already acknowledged in 128,
   the normal opening correctly goes to Postseason; that choice remains saved.
2. Tap top **Stories**, then **Test opening flow · private QA**. A clearly labelled
   demo update notice appears first. Dismiss it: the hook card has Dismiss/Play and
   no chart or animation. The demo does not advertise an actual newer release.
3. Dismiss the card and verify Postseason. Force-close/reopen: the normal flow must
   not repeat the acknowledged story. The explicit QA test remains repeatable.
4. Run the QA test again, Dismiss the notice and tap Play. Check the larger white
   heading, smaller yellow text, exact **172⅔**, the Japan **2023–25** interval,
   axes and Replay; there is no text below the chart. Dismiss or completed playback
   returns to Postseason. Ordinary manual replay remains available from Stories.
5. Optionally use **Open TestFlight to update** in the demo: it uses the existing
   real TestFlight handoff and returns to the card after foreground return; failure
   shows the existing instructions. Check large text/reduced motion on your device.

Normal real-update checks still precede any automatic story. Since private 129 is
newer than publicly advertised 127, a real newer-update notice is not expected on
Scott's newly installed build; the labelled QA notice enables this test without
manufacturing or publishing a fake release.

## Isolation and facts

The opt-in `qaOpeningReplay` flag exists only in the private bundled preview
envelope. Remote manifest/payload JSON cannot enable this control. The default
`PostseasonLaunchFlow` refuses rehearsal; only the QA view creates an allowed,
separate flow with **no release candidate**. It reuses existing notice, TestFlight
handoff, failure instructions, pinned card and renderer code. QA Play/Dismiss has
no normal-persistence callback. Each explicit replay receives a fresh view run ID;
the story's stable ID and SHA remain unchanged.

Griffin's original payload SHA is unchanged:
`3b898e555f41a1c36c9113f171c2d034d83639fe43ebeec52a04735347ae7174`.
Fresh official MLB regular-season career data still matches yearly outs
**5, 0, 19, 0, 0, 0, 518**. The Japan interval marks zero MLB innings, not inactivity.
The official schedule was rechecked: Griffin remains Cleveland's probable starter
for game 849820 at **2026-10-13T00:00:00Z** (October 12, **8 pm EDT**).

The automatic opening and relative “tonight” heading retain that original expiry.
It is **not extended**. After the deadline, normal opening skips it. Explicit QA
and ordinary manual reading use the archival story title; supporting numerical
facts remain unchanged. The QA card also retains the approved yellow factual
subtext rather than an expired “next start” summary.

Only the sole-member Hub Ball Internal group is authorized. Do not assign Family,
submit external beta review, advertise 129 globally, or notify external testers.
Before any separately authorized public candidate, decide whether the labelled QA
control should remain visible; the generic `prepare_featured_preview.py` packer
omits this private flag by default. Disabling the flag does not change normal
story behavior or require a data/template redesign. Compatible future stories
remain remote content updates after the bootstrap.

Verification uses final current-source native suites, phone/iPad UI cases, content,
publisher and gateway checks, atlas and signed archive identity. Physical TestFlight
installation/playback is left to Scott, not inferred from simulator results.
