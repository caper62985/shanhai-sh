# 山海 SH

Android app based on FlClash (https://github.com/chen08209/FlClash),
pinned upstream commit 3bd22c49e67c1ae805a6278d102bd317435ad844.

This private repository holds only the Shanhai overlay (UI/branding)
plus the build workflow. CI clones the upstream source, applies
`overlay/`, generates launcher icons from the site logo, and builds
the arm64 APK as a workflow artifact.

Licensed under GNU GPL-3.0; see LICENSE. Upstream source and license
are retained in the build.
