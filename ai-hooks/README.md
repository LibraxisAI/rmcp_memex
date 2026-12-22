# rmcp-memex AI Hooks

Claude Code hooks for rmcp-memex integration.

## Hooks

| Hook | Event | Purpose |
|------|-------|---------|
| `memex-startup.sh` | SessionStart | Loads project context from memex at session start |
| `memex-context.sh` | PostToolUse:Grep | Augments search results with memex context |

## Installation

```bash
cp ai-hooks/*.sh ~/.claude/hooks/
chmod +x ~/.claude/hooks/memex-*.sh
```

## Configuration

Add to `~/.claude/settings.json`:

```json
{
  "hooks": {
    "SessionStart": [
      {
        "hooks": [{ "type": "command", "command": "~/.claude/hooks/memex-startup.sh" }]
      }
    ],
    "PostToolUse": [
      {
        "matcher": "Grep",
        "hooks": [{ "type": "command", "command": "~/.claude/hooks/memex-context.sh" }]
      }
    ]
  }
}
```

## Environment Variables

| Variable | Default | Description |
|----------|---------|-------------|
| `MEMEX_DB_PATH` | Auto-detected | Override the LanceDB directory |
| `MEMEX_NAMESPACE` | `cloud` | Default namespace to search |
| `MEMEX_LIMIT` | `3` | Max results to return |

Both hooks use `MEMEX_DB_PATH` when it is set to a non-empty value. Otherwise,
they look for `~/.rmcp-servers/rmcp-memex/lancedb` first and fall back to
`~/.ai-memories/lancedb` if only the legacy directory exists. If the selected
directory is missing, the hooks exit without a search.

The startup hook caches searches for one hour for each working directory and
database path.

---

Vibecrafted with AI Agents by Vetcoders (c)2026
