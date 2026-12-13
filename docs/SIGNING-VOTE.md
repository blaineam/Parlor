# Signing vote: issue text and how it works

Windows builds are unsigned, so SmartScreen shows "unknown publisher". A proper certificate costs money every month, so it is bought only if enough people want it. The vote is a thumbs-up reaction on one public GitHub issue: one per GitHub account, no server, no analytics, nothing collected by Parlor (the App Privacy label stays "Data Not Collected").

Nothing here has been posted. The owner posts the issue, then puts its URL in `data/signing-vote.json` (`url`) and rebuilds the site (`python3 -I scripts/build-site.py`). That one file feeds the download page, the Windows app (Settings > About > Signed builds) and `scripts/signing-vote-count.sh`. An empty `url` hides the vote everywhere. N is `threshold` in the same file (default 40); if you change it, change the "40" in the issue text below to match.

Count at any time: `scripts/signing-vote-count.sh` (needs `gh auth login`).

## Issue title

Windows signing: vote with a thumbs-up if you want signed builds

## Issue body

```markdown
**Do you want Parlor for Windows to be signed? Vote by giving this issue a thumbs-up (👍). Please do not post "+1" comments, the reaction is the vote.**

**What signing changes.** Windows builds of Parlor are not signed today. When you run one, Windows SmartScreen may say "Windows protected your PC" and list the publisher as unknown. You can still run it (More info, then Run anyway), and every release has a SHA-256 checksum file to verify the download. With a proper certificate that warning goes away, and the installer package (.msix) can install normally. Signing does not change what the app does.

**What it costs.** Microsoft's Artifact Signing is a monthly subscription, about $10 a month at the time of writing (price to be re-checked before subscribing). That is paid out of pocket by one person.

**Why this is a vote.** Parlor is free and optional, and one person makes 24+ apps. A monthly bill is only worth it if enough people want it, and Parlor deliberately has no analytics, so there is no other way to count. A reaction on a public issue counts one per GitHub account and collects nothing.

**The threshold.** If this issue reaches **40** thumbs-up, I will subscribe and turn signing on for the next Windows release. Until then builds stay unsigned. Signed builds will still be open source, built from the public code by the same automated workflow.

You can vote without a GitHub account only by asking someone who has one; the project does not collect votes anywhere else.
```

Suggested labels: `windows`, `question`. Pin the issue if you like. Close it as completed when signing ships.
