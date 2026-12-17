# Optional approval hook

You probably don't need this. Since Kiro 1.7.25, Kiro records approval requests in the session log (`pending_interaction` / `interaction_resolved` in `messages.jsonl`), and the extension reads them. This hook is a second signal in case a future Kiro stops writing those entries.

Install:

```sh
mkdir -p ~/Library/Application\ Support/me.kairyu.kiro-meter ~/.kiro/hooks
cp hooks/kiro-meter-hook.sh ~/Library/Application\ Support/me.kairyu.kiro-meter/
chmod +x ~/Library/Application\ Support/me.kairyu.kiro-meter/kiro-meter-hook.sh
cp hooks/kiro-meter-approval.json ~/.kiro/hooks/
```

Uninstall: delete `~/.kiro/hooks/kiro-meter-approval.json`.

The hook saves the `PermissionRequest` payload to `~/Library/Application Support/me.kairyu.kiro-meter/hook-events/`. The extension shows `waiting` while the payload names one of the window's sessions and the session has not moved on since. Payloads older than an hour are deleted.
