# 山海 SH

Android app based on FlClash (https://github.com/chen08209/FlClash),
pinned upstream commit 3bd22c49e67c1ae805a6278d102bd317435ad844.

This repository contains the Shanhai Android overlay (UI/branding),
focused compatibility patches, and the reproducible build workflow.
CI checks out the pinned upstream source, applies the Shanhai overlay
and patches, generates launcher icons from the supplied brand assets,
and builds the ARM64 APK as a workflow artifact.

Licensed under GNU GPL-3.0; see LICENSE. Upstream source and license
are retained in the build.
