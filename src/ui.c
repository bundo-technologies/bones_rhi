/* bones_rhi UI layer: primitives and baked-font text as RhiCmd commands.
 *
 * Shared by every backend. The functions are pure command generators: they
 * touch no GPU state, so they compile and run on the host as well as on the
 * PS3 PPU. src/rsx/ui.c is a thin translation unit that includes this file to
 * keep the RSX build's object list unchanged.
 *
 * The baked font lives in font_data.h; text is expanded into one
 * RHI_CMD_BLEND_RECT per vertical run of lit pixels, so the command stream
 * still carries only quads and the backend needs no font atlas.
 */
#include <stddef.h>

#include "../bindings/rhi.h"
#include "font_data.h"

int rhi_ui_fill(RhiCmd *cmds, int i, int max,
                int x, int y, int w, int h, uint32_t rgb)
{
  if (i >= max || w <= 0 || h <= 0)
    return i;
  cmds[i].kind = RHI_CMD_FILL_RECT;
  cmds[i].x = x;
  cmds[i].y = y;
  cmds[i].w = w;
  cmds[i].h = h;
  cmds[i].u0 = cmds[i].v0 = cmds[i].u1 = cmds[i].v1 = 0;
  cmds[i].color = rgb;
  return i + 1;
}

int rhi_ui_blend(RhiCmd *cmds, int i, int max,
                 int x, int y, int w, int h, uint32_t argb)
{
  if (i >= max || w <= 0 || h <= 0)
    return i;
  cmds[i].kind = RHI_CMD_BLEND_RECT;
  cmds[i].x = x;
  cmds[i].y = y;
  cmds[i].w = w;
  cmds[i].h = h;
  cmds[i].u0 = cmds[i].v0 = cmds[i].u1 = cmds[i].v1 = 0;
  cmds[i].color = argb;
  return i + 1;
}

static const uint16_t *glyph_for(unsigned char c)
{
  if (c < RHI_FONT_FIRST || c > RHI_FONT_LAST)
    return rhi_font_glyphs['?' - RHI_FONT_FIRST];
  return rhi_font_glyphs[c - RHI_FONT_FIRST];
}

static unsigned glyph_adv(unsigned char c)
{
  if (c < RHI_FONT_FIRST || c > RHI_FONT_LAST)
    return rhi_font_advance['?' - RHI_FONT_FIRST];
  return rhi_font_advance[c - RHI_FONT_FIRST];
}

int rhi_ui_text_width(const char *s, int scale)
{
  int n = 0;
  if (scale < 1)
    scale = 1;
  /* advances are the face's true advances, so the sum IS the string width */
  for (; s && *s; s++)
    n += (int)glyph_adv((unsigned char)*s);
  return n * scale;
}

int rhi_ui_text_height(int scale)
{
  return (scale < 1 ? 1 : scale) * RHI_FONT_CELL_H;
}

int rhi_ui_text(RhiCmd *cmds, int i, int max,
                int x, int y, const char *s, int scale, uint32_t argb)
{
  int pen = x;

  if (scale < 1)
    scale = 1;
  if (i >= max)
    return i;

  for (; s && *s; s++) {
    const uint16_t *g = glyph_for((unsigned char)*s);
    int c;

    for (c = 0; c < RHI_FONT_CELL_W; c++) {
      uint16_t bits = g[c];
      int r = 0;

      /* one quad per vertical run of lit pixels in this column */
      while (r < RHI_FONT_CELL_H) {
        int start;
        if (!(bits & (1u << r))) {
          r++;
          continue;
        }
        start = r;
        while (r < RHI_FONT_CELL_H && (bits & (1u << r)))
          r++;
        i = rhi_ui_blend(cmds, i, max, pen + c * scale,
                         y + start * scale, scale, (r - start) * scale,
                         argb);
        if (i >= max)
          return i;
      }
    }
    pen += (int)glyph_adv((unsigned char)*s) * scale;
  }
  return i;
}
