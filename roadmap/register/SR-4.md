---
kind: usability
family: Process
status: open
opened: 2026-12-17
activation: Next change to shared item publication or retrieval in scripts/sharedstate.py
effort: S
impact: M
count: 0
---

When a manager in another clone refreshes after finish, the report
vanishes from its running items. The done ref retains the report but
sharedstate.fetch_others only materializes running refs.

Completion: A two-clone test shows a manager can find an unread report
even when the first refresh follows finish.
