# bones_rhi

A small, deterministic 2D render hardware interface for pixel-art games.
It grew out of the Stardew Valley PS3 port renderer (`ps3_rsx2d`) and keeps
that project's resource contract: a fixed command budget, fixed texture slots
and no per-frame allocation.

The public API is defined in Nim (`src/bones_rhi.nim`); backends implement it
in C (RSX first, Vulkan later, plus a headless backend for tests).

## Design rules

- **PS3 budget is the contract**: 8192 commands per frame, 15 texture slots,
  integer coordinates, nearest sampling, no mipmaps. Every backend honours it.
- **Ordered command stream**: fill, blend, textured quad, textured quad with
  alpha, UI-cutout quad, clip push/pop. Submission order is paint order.
- **Compile-time backend**: `-d:bonesRhiNull` selects the headless backend;
  otherwise the RSX backend is used. No runtime dispatch, no hidden allocation.
- **Text is geometry**: the backend expands its baked font into quads, and
  the shared SpriteFont path (`src/text.nim`) lays out caller-supplied glyph
  metrics into textured quads. No strings reach a backend.

## Layout

```
src/bones_rhi.nim   public types, constants and API
src/rhi_null.nim    headless backend (included by -d:bonesRhiNull)
src/rhi_rsx.nim     RSX bindings (included by default)
src/text.nim        text layout for the shared SpriteFont path
src/rsx/            C backend for the PS3 RSX (fork of ps3_rsx2d)
bindings/rhi.h      public C ABI shared by the backends
tests/              ABI and headless behaviour checks
docs/RHI_CONTRACT.md  the normative contract
```

## Build

```
nimble test                 # headless backend (host)
nim c -d:bonesRhiNull ...   # explicit headless selection
```

## Documents

- `docs/RHI_CONTRACT.md` — normative behaviour, binding on every backend.
- `docs/3D_PLAN.md` — the planned 3D core: RSX as the floor, resource handles,
  new opcodes, the material library, phases and non-goals. Planned only; the
  shipped 2D contract is unaffected.

The RSX backend is cross-compiled with the PSL1GHT toolchain as part of the
game build.
