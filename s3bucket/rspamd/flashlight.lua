-- Copyright 2020-2026 Samson (https://github.com/georgio-sd)
-- SPDX-License-Identifier: LicenseRef-PolyForm-Shield-1.0.0 (see LICENSE)
--
-- Flashlight's selectors for the limits on outgoing mail (/etc/rspamd/local.d/ratelimit.conf, docs/INSTALL.md "Limits
-- on outgoing mail"): mail to colleagues has an allowance of its own, larger than the one for mail to the outside.
--   user_inside    the logged-in user, for a message whose recipients are all in the user's own mail domain
--   user_outside   the logged-in user, for any other message
-- (the webmail sends the invitations to a meeting as a letter to each participant). base.sh puts this file into
-- /etc/rspamd/lua.local.d at every install.

local lua_selectors = require "lua_selectors"

local function domain(address)
  return address:lower():match('@([^@]+)$')
end

-- the user, and whether every recipient is in the user's domain
local function sender(task)
  local user = task:get_user()
  if not user then
    return nil
  end
  user = user:lower()
  local own = domain(user)
  local rcpts = task:get_recipients('smtp') or {}
  if not own or #rcpts == 0 then
    return user, false
  end
  for _, rcpt in ipairs(rcpts) do
    if domain(rcpt.addr or '') ~= own then
      return user, false
    end
  end
  return user, true
end

lua_selectors.register_extractor(rspamd_config, 'user_inside', {
  get_value = function(task)
    local user, inside = sender(task)
    if user and inside then
      -- (a name of its own: with the same numbers in both limits they would share one counter)
      return user .. ' inside', 'string'
    end
    return nil
  end,
  description = 'Logged-in user, for a message to the own mail domain only (Flashlight)',
})

lua_selectors.register_extractor(rspamd_config, 'user_outside', {
  get_value = function(task)
    local user, inside = sender(task)
    if user and not inside then
      return user, 'string'
    end
    return nil
  end,
  description = 'Logged-in user, for a message with a recipient outside the own mail domain (Flashlight)',
})
