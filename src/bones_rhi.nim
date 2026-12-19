## bones_rhi — deterministic 2D render hardware interface.
##
## The public API is defined here in Nim; the backend is chosen at compile
## time: `-d:bonesRhiNull` for the headless test backend, `-d:bonesRhiVulkan`
## for the Vulkan 1.3 desktop backend, otherwise the RSX backend. Backends are
## `include`d, so every call is a direct static call with no runtime dispatch
## and no allocation.
##
## The contract types and constants live in rhi_types.nim and are re-exported
## here, so `import bones_rhi` keeps giving every caller the full 2D API.
##
## See docs/RHI_CONTRACT.md for the normative behaviour.

import rhi_types
export rhi_types

when defined(bonesRhiNull):
  include rhi_null
elif defined(bonesRhiVulkan):
  include rhi_vulkan
else:
  include rhi_rsx
