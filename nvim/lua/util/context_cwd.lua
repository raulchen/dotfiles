-- The directory the user is working in for the current context, e.g. the
-- folder focused in a file explorer. Plugins that know such a directory
-- register a provider; consumers like pickers call `get()`. Neither side
-- depends on the other.
local M = {}

---@class util.ContextCwdProvider
--- Directory for the current context, or nil when the provider has none.
---@field dir fun(): string?
--- Step aside because a consumer is about to open its own window, e.g. close
--- a floating explorer that would otherwise close itself, and the consumer's
--- window with it, once it loses focus.
---@field leave? fun()

---@type util.ContextCwdProvider[]
local providers = {}

---@param provider util.ContextCwdProvider
function M.register(provider)
  table.insert(providers, provider)
end

--- The first directory a provider returns, or nil if none applies.
---@param opts? { leave?: boolean } leave: call that provider's `leave`.
---@return string?
function M.get(opts)
  for _, provider in ipairs(providers) do
    local ok, dir = pcall(provider.dir)
    if ok and dir and vim.fn.isdirectory(dir) == 1 then
      if opts and opts.leave and provider.leave then
        provider.leave()
      end
      return dir
    end
  end
end

--- The context directory, else the current buffer's directory (the cwd for
--- a buffer without a name).
---@param opts? { leave?: boolean } See `get()`.
---@return string
function M.buffer_dir(opts)
  return M.get(opts) or vim.fn.expand("%:p:h")
end

return M
