# Dynamic Notch project workflow

- Work in this existing checkout. Keep edits, build staging, logs, screenshots, and recordings inside the project. Use `.build/` for temporary files and `dist/` for deliverables.
- After a completed implementation task, run the relevant tests and refresh the local application with `Scripts/build.sh --universal`. Verify the new `dist/Dynamic Notch.app` and `dist/Dynamic-Notch-macOS.zip` before removing superseded local app copies or archives.
- Commit the completed source changes locally after verification. Keep generated builds and review media out of Git. Push, publish a release, or change the version only when explicitly requested.
