-- A stand-in adapter whose command is not installed, for harness_missing.
return {
  name = "absent", app = "absent", bin = "no-such-harness-anywhere", tier = "exit",
  models = {}, efforts = {}, access = { ["read-only"] = true, write = true, ["write+push"] = true },
  detect = function() return false end,
}
