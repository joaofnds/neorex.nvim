---@meta

-- The portion of the Rex configuration API used by the companion bindings.
---@alias RexDirection "left" | "down" | "up" | "right"
---@alias RexKeyHandler fun(ctx: { block_id?: string }, ev: { keybinding: string, prefix?: string[] }): boolean
---@alias RexForeground { name: string, path?: string, invoked_path?: string, argv0?: string }
---@alias RexProcess { foreground?: RexForeground, last_exit?: { exit_code?: integer } }
---@alias RexProcessLookup fun(creator: "com.superlogical.terminal", method: "process", args: { block_id?: string }): RexProcess?, string?
---@alias RexDescribeBlock fun(args: { block_id: string }): { block: { creator_name?: string } }?, string?
---@alias RexFocusDirection fun(args: { direction: RexDirection }): { revision: integer }?, string?

---@class Rex
---@field bind fun(key: string, handler: RexKeyHandler)
---@field block { call: RexProcessLookup }
---@field session { focus_direction: RexFocusDirection, describe_block: RexDescribeBlock }
rex = {}
