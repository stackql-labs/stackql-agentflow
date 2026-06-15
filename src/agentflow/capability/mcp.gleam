//// Vendored MCP tool capability - placeholder.
////
//// Wiring real MCP tools is later work. This exposes the shape: an MCP tool is
//// just another World capability. The interpreter is an honest stub that refuses
//// to actuate this session rather than faking a result.

import agentflow/capability.{type Capability}
import agentflow/effect
import agentflow/message.{ToolResult}

pub fn tool_capability(name: String) -> Capability {
  capability.new(name, fn(eff) {
    Ok(ToolResult(
      name,
      "mcp capability '"
        <> name
        <> "' not wired this session (action: "
        <> effect.action(eff)
        <> ")",
      True,
    ))
  })
}
