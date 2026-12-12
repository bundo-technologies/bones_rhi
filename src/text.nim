## Text layout for bones_rhi.
##
## The PS3 backend still expands text with its baked bitmap font. This module
## is the future home of the shared SpriteFont path: an atlas plus metrics
## (glyph bounds, kerning, line spacing, default character) extracted by
## `tools/assetdump`, laid out into RhiCmd quads so every backend renders the
## same glyphs.
##
## Interface sketch (implemented once the font data exists):
##
##   type RhiFont* = object
##     atlas*: int            # texture slot holding the glyph atlas
##     lineHeight*, ascent*: int
##     glyphs*: seq[RhiGlyph]
##
##   proc rhiTextFont*(cmds: ptr RhiCmd, index, maxCommands: int,
##                     font: RhiFont, x, y: int32, text: string,
##                     scale: int, tint: uint32): int
##
## Until then callers use the backend `uiText*` procs, which match this
## layout for the baked font.
