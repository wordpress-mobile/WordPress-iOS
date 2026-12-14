# Release Process

WordPress and Jetpack for iOS ship from `trunk`. CI uploads every `trunk` commit to TestFlight. A release is one of those builds, promoted step by step. Nothing is rebuilt, and there are no release branches.

The process shows information and a person decides. For example, the list of builds shows which ones failed CI, but the release manager can still pick any of them.

## From a commit to the App Store

```mermaid
flowchart LR
    subgraph GH["GitHub"]
        Trunk["Commit on trunk"]
        Draft["Draft release"]
        Published["Published release and tag"]
    end

    subgraph BK["Buildkite"]
        Build["Build WordPress and Jetpack"]
        Pick{{"Wednesday: pick a build"}}
        Confirm{{"Monday: pick a build to submit"}}
    end

    subgraph ASC["App Store Connect"]
        Internal["TestFlight: internal testers"]
        Beta["TestFlight: public beta"]
        Review["App Store review"]
        Store["App Store"]
    end

    Trunk --> Build --> Internal
    Internal --> Pick
    Pick -->|"Apple beta review"| Beta
    Beta --> Confirm
    Confirm --> Review
    Confirm --> Draft
    Review -->|"Release manager releases"| Store
    Draft -->|"Release manager publishes"| Published
```

## Stages

| Stage | When | What happens | Who acts |
| --- | --- | --- | --- |
| Internal build | Every `trunk` commit | Buildkite builds both apps and uploads them to TestFlight for internal testers. | Nobody |
| Translations | Daily | Buildkite opens or updates a pull request with new translations from GlotPress. See [localization-pipeline.md](./localization-pipeline.md). | A developer approves the pull request |
| Public beta | Wednesday | Buildkite lists recent `trunk` builds in Slack. The picked build goes to public beta testers after Apple's beta review. | The release manager picks a build |
| Submission | Monday | Buildkite lists the builds in public beta in Slack. It submits the picked build for App Store review for both apps and creates a draft GitHub release. | The release manager picks a build, or chooses not to submit |
| Release | After Apple approves | The version goes to users through a 7-day phased release. | The release manager releases the version and publishes the GitHub release |

Every promotion uses a build that is already in App Store Connect. WordPress and Jetpack share a build code, so each pick covers both apps.

## The weekly cycle

```mermaid
sequenceDiagram
    actor RM as Release manager
    participant Slack
    participant BK as Buildkite
    participant ASC as App Store Connect
    participant GH as GitHub

    Note over RM,GH: Wednesday
    BK->>ASC: List recent trunk builds
    BK->>Slack: Post the builds with their CI results
    RM->>BK: Pick a build
    BK->>ASC: Add the build to public beta
    ASC->>ASC: Apple beta review, up to a day
    Note over ASC: Public beta testers get the build

    Note over RM,GH: Monday
    BK->>ASC: List the builds in public beta
    BK->>Slack: Post the builds with who picked each one
    RM->>BK: Pick a build
    BK->>ASC: Create the version, attach the build, submit for review
    BK->>GH: Create a draft release at the commit of the build
    ASC->>ASC: App Store review

    Note over RM,GH: After Apple approves
    ASC->>RM: Email that the version is approved
    RM->>ASC: Release the version
    RM->>GH: Publish the release
    Note over ASC: Phased release over 7 days
```

## What the release manager does

Buildkite mentions the release manager in Slack when a step needs a person.

1. **Wednesday: pick a build.** Open the link in the Slack message. The list shows each build's commit message and CI result. No build is preselected. Pick one. Apple's beta review can take up to a day before testers get the build.
2. **Monday: pick the build to submit.** The list shows each build in public beta that is newer than the App Store version: its CI result, its beta review state, and who picked it for public beta and when. The Slack message also shows the state of each app in App Store Connect. Pick a build to submit both apps for App Store review. Pick "Don't submit this week" to keep the builds in beta and decide again next week.
3. **After Apple approves: release.** Release the version for each app in App Store Connect. Then publish the draft GitHub release, which creates the version tag.

Phased release is on. Apple gives the update to more users each day for 7 days. To stop a bad release from spreading, pause the phased release in App Store Connect.

## Builds and versions

- **Build code.** Each build has the code `<version>.0.<Buildkite build number>`, for example `27.6.0.36754`. The last part identifies the CI build, and through it the commit.
- **Version.** CI reads the version from App Store Connect when it builds: the version after the newest one that Apple has approved. Nobody edits a version number to start a release.
- **During App Store review.** While Apple reviews a version, new `trunk` builds keep that version. Those builds cannot become the next release. If the review is still running on Wednesday, pick a build after Apple approves.
- **Beta review warm-up.** Once a new version appears, a daily job submits one build to Nightly Beta Testers so Apple's first-of-version beta review can finish ahead of Wednesday's pick. The job does nothing once a build of that version is in review or approved, and Wednesday's pick expires any other in-review build so the chosen build takes priority.
- **GitHub release.** The draft release points at the commit of the submitted build. Publishing it creates a tag named after the version, for example `27.6`.

## Release notes

Every release uses the same fixed text. There are no notes written for each release.

- TestFlight shows the text to public beta testers as "What to Test".
- The App Store shows the text as "What's New".
- The App Store text is translated. The translations come from GlotPress. TestFlight shows the English text.

## When a step fails

Each step handles WordPress and Jetpack separately and reports the result for each app in Slack. If one app fails, fix the cause and run the step again. Running it again does not repeat the work for the app that already succeeded.

## Skipping a release

To skip a week, do not pick a build on Wednesday. The pick stays open in Buildkite until someone cancels that build. On Monday, Buildkite finds no new build in public beta and reports that there is nothing to release.

If a build is already in public beta, pick "Don't submit this week" on Monday. Buildkite lists the same build again the next Monday. It is fine to release a build that has been in beta for a while.

`trunk` builds and translation pull requests continue during a skipped week. The next release contains everything merged since the last one.

## Not covered

- **Hotfixes.** There is no path to patch a version that is already released. A fix goes to `trunk` and ships in the next release.
- **Rejected builds.** There is no path to patch a build that Apple rejected.
- **Quality checks.** The process does not block a build for failing CI, crash rates, or time in beta. The release manager decides.
