# ORBIT (iOS app)
- This repo is PUBLIC (free, unlimited CI builds). Plans, ideas and business docs live in `docs/`, a separate PRIVATE
  repo (junkiedeck/orbit-docs) nested here: commit them with `git -C docs ...`. Read `docs/PROJECT.md` first.
- Never commit personal data (emails, personal phone numbers, the phone's UDID, keys). `.git/hooks/pre-push` refuses
  the old private history (junkiedeck/orbit-ios-archive).
- Scope: SEE / ACT / GROW, and features on the cut list stay out.
- No Mac on this PC: CI is the compiler. Builds are free, but read Swift carefully before pushing anyway.
- The backend is Rose's portal (`~/jarvis/jarvisx/portal.py`). Don't add Supabase, Google Places or ElevenLabs until something there can't do the job.
- Pushing to main triggers a build. Installing on the phone uses `tools/orbit_ios.py install`.
