# Airframe MCP

The bundled macOS 15+ server uses the [Swift MCP SDK](https://github.com/modelcontextprotocol/swift-sdk). It talks to Airframe through the per-user socket. Airframe must be running to read its desktop or control windows.

## Local clients

From the Airframe menu, choose **MCP → Copy Read-Only JSON** or **Copy JSON with Window Control**. Merge the resulting entry into your client’s settings.

For manual setup, run `make build` from the repository root, then give a stdio-capable client the absolute path to the executable. Replace the sample path with the output of `printf '%s/dist/airframe-mcp\n' "$PWD"` at that root.

```json
{
  "mcpServers": {
    "airframe": {
      "command": "/absolute/path/to/airframe/dist/airframe-mcp",
      "args": []
    }
  }
}
```

Two tools are available by default. **airframe_status** reports the manager and permissions. **airframe_desktop** returns the current desk, displays, workspaces, groups, logical window IDs and a state token. The result omits titles by default. App names and workspace names can still disclose context.

- Add `--allow-control` to `args` to expose 15 control tools.
- Add `--include-titles` only if you want to share window titles with that client.
- Use `python3 scripts/check_mcp.py` from the root to check discovery and status in both modes. It sends no window actions.

## Control flow

Read `airframe_desktop` first. Use the returned `state` and string IDs for one requested change, then read the desktop again. The bridge checks the active manager, process, instance and revision. If another action changed the layout, refresh and check the target again.

For example, after checking that **3** has windows and **Z** is blank on this desk, call `airframe_move_workspace` with these arguments.

```json
{
  "state": "<state from the latest airframe_desktop response>",
  "source": "3",
  "destination": "Z"
}
```

| Scope | Available tools |
| --- | --- |
| Focus and projection | `airframe_focus_window`, `airframe_focus_group`, `airframe_set_group_zoom`, `airframe_set_center_focus`, `airframe_set_fullscreen` |
| Workspace and display | `airframe_switch_workspace`, `airframe_move_workspace`, `airframe_move_to_workspace`, `airframe_move_to_monitor` |
| Desks | `airframe_switch_desk`, `airframe_send_to_desk` |
| Layout | `airframe_arrange_window`, `airframe_set_layout`, `airframe_resize`, `airframe_balance` |

There is no general command runner, shell tool or quit-apps tool. A native transfer through `airframe_send_to_desk` can change which macOS Space contains the selected window. Use its logical window ID from the current desktop snapshot.

## ChatGPT

If your workspace supports custom MCP connections with a tunnel, follow the [ChatGPT connection guide](https://help.openai.com/en/articles/12584461-connecting-custom-mcp-servers-in-chatgpt) and [Secure MCP Tunnel guide](https://developers.openai.com/api/docs/guides/secure-mcp-tunnels). Choose a local stdio server on this Mac. Start with read-only access. The following example assumes the tunnel client is installed, your tunnel ID is in `TUNNEL_ID`, and the OpenAI control-plane key is available to the tunnel client in its environment.

```sh
tunnel-client init --sample sample_mcp_stdio_local --profile airframe \
  --tunnel-id "$TUNNEL_ID" --mcp-command "$PWD/dist/airframe-mcp"
tunnel-client doctor --profile airframe --explain
tunnel-client run --profile airframe
```

Keep the client running during discovery and use. If you choose to enable window controls, append `--allow-control` to the server command and refresh the tool list in the client. The Airframe build never creates a tunnel or connects your account.

## Optional local HTTP transport

For a client supporting Streamable HTTP, supply a random bearer token through `AIRFRAME_MCP_TOKEN` to the server and configure the same token in the client. Tokens must be 32–4096 printable ASCII characters without spaces or commas. Keep the token out of configuration committed to source control.

```sh
./dist/airframe-mcp --http 8765
```

The endpoint is `http://127.0.0.1:8765/mcp`. The listener is loopback-only. It checks Host, Origin when present and the Authorization header. The same read-only and title defaults apply.
