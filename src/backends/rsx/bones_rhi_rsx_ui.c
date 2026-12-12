/* bones_rhi RSX UI layer: primitives and text as RhiCmd commands. */
#include <stddef.h>

#include "bones_rhi_rsx.h"
#include "bones_rhi_rsx_font.h"

int bones_rhi_ui_fill(RhiCmd *cmds, int i, int max,
                      int x, int y, int w, int h, uint32_t rgb)
{
  if (i >= max || w <= 0 || h <= 0)
    return i;
  cmds[i].kind = BONES_RHI_CMD_FILL_RECT;
  cmds[i].x = x;
  cmds[i].y = y;
  cmds[i].w = w;
  cmds[i].h = h;
  cmds[i].u0 = cmds[i].v0 = cmds[i].u1 = cmds[i].v1 = 0;
  cmds[i].color = rgb;
  return i + 1;
}

int bones_rhi_ui_blend(RhiCmd *cmds, int i, int max,
                       int x, int y, int w, int h, uint32_t argb)
{
  if (i >= max || w <= 0 || h <= 0)
    return i;
  cmds[i].kind = BONES_RHI_CMD_BLEND_RECT;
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
  if (c < BONES_RHI_FONT_FIRST || c > BONES_RHI_FONT_LAST)
    return rsx2d_font['?' - BONES_RHI_FONT_FIRST];
  return rsx2d_font[c - BONES_RHI_FONT_FIRST];
}

static unsigned glyph_adv(unsigned char c)
{
  if (c < BONES_RHI_FONT_FIRST || c > BONES_RHI_FONT_LAST)
    return rsx2d_font_adv['?' - BONES_RHI_FONT_FIRST];
  return rsx2d_font_adv[c - BONES_RHI_FONT_FIRST];
}

int bones_rhi_ui_text_width(const char *s, int scale)
{
  int n = 0;
  if (scale < 1)
    scale = 1;
  /* advances are the face's true advances, so the sum IS the string width */
  for (; s && *s; s++)
    n += (int)glyph_adv((unsigned char)*s);
  return n * scale;
}

int bones_rhi_ui_text_height(int scale)
{
  return (scale < 1 ? 1 : scale) * BONES_RHI_FONT_CELL_H;
}

int bones_rhi_ui_text(RhiCmd *cmds, int i, int max,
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

    for (c = 0; c < BONES_RHI_FONT_CELL_W; c++) {
      uint16_t bits = g[c];
      int r = 0;

      /* one quad per vertical run of lit pixels in this column */
      while (r < BONES_RHI_FONT_CELL_H) {
        int start;
        if (!(bits & (1u << r))) {
          r++;
          continue;
        }
        start = r;
        while (r < BONES_RHI_FONT_CELL_H && (bits & (1u << r)))
          r++;
        i = bones_rhi_ui_blend(cmds, i, max, pen + c * scale,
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