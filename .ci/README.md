# CI

The pinned swift-ci caller reads `action.json`. `swift-ci run <check>` is the
same entry point locally. Fixture preparation runs before each selected test
leg; the flag-free consumer leg also compiles the Foundation-free core on its
warm tree. The existing root dolly baseline remains in force.

Special integrations are `commands` of `action.json`, so swift-ci plans, caches and runs them like its own checks: API
compatibility on PRs (`api-stability.sh`), the five Apple SDK and triple builds as one job that tries every one
(`cross-compile.sh`, nightly and manual), and the macOS thread and Linux address+undefined sanitizers, which run on every
push and, on a PR, only when it touches the unsafe scanner or the concurrency layer (`paths`). Linux fuzzing with crash
artifacts, hosted-runner benchmark baseline generation, and combined DocC link validation/Pages deployment remain jobs of
the caller, since they upload artifacts or deploy. Fuzz and benchmark jobs run on schedule or manual dispatch rather than
on every push. `update_baseline` remains a manual input. DocC builds once, with warnings as errors, and deploys that same
site only from main.

Per-change Linux ASan is handled by swift-ci. Its Linux runtime suppressions
are documented in swift-ci's `.ci/probes`; they do not disable leak detection.
