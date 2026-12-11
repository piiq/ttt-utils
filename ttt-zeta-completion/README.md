# Zeta completion

Inline Zeta edit predictions.

[Installation](../README.md#installation). Set the endpoint in TTT's `settings.json`, then run `Reload Settings`:

```json
{
  "zeta": {
    "endpoint": "http://localhost:8000/v1/completions"
  }
}
```

The server must support Zeta's edit-prediction format and accept requests without authentication. Allowed hosts are listed in `permissions.network.http` in [plugin.ttt.json](plugin.ttt.json). To add a host, edit that list, reload, and approve the changed permissions. Other settings and their defaults are defined in [init.lua](init.lua).

Type with one cursor and no selection, then pause. Tab accepts a preview, Escape dismisses it, and Ctrl+Z undoes acceptance. With no preview, Tab passes through to TTT. Enter accepts an item in the LSP completion popup.

`Zeta: Status` shows configuration, requests, and errors. The model may return no change. `Zeta: Request suggestion` requests immediately; `Zeta: Toggle automatic suggestions` pauses or resumes requests for the session.

Requests send surrounding file content, the file path, and recent edits to the endpoint.
