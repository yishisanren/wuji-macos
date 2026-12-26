-- Where in the input the part begins that is not chosen yet: the keyboard's list of syllables starts there. No key is handled here.
local function tell(ctx)
    local seg = ctx.composition:back()
    ctx:set_property("nine_start", tostring(seg and seg._start or 0))
end
return {
    init = function(env)
        local ctx = env.engine.context
        env.told = { ctx.update_notifier:connect(tell), ctx.select_notifier:connect(tell) }
    end,
    fini = function(env) for _, c in ipairs(env.told) do c:disconnect() end end,
    func = function() return 2 end,
}
