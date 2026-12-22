#ifndef DRAW_CACHE
#define DRAW_CACHE

#include <algorithm>
#include "atlas.h"
#include "coordsbuffer.h"
#include "graphics.h"
#include "painter.h"

class DrawCache {
public:
    static const int MAX_SIZE = 65536;
    static const int HALF_MAX_SIZE = MAX_SIZE / 2;

    void draw();
    void bind();
    void release();
    bool hasSpace(int size) {
        return size + m_size < MAX_SIZE;
    }
    inline int getSize() { return m_size; }
    void addRect(const Rect& dest, const Color& color);
    void addTexturedRect(const Rect& dest, const Rect& src, const Color& color);
    void addCoords(CoordsBuffer& coords, const Color& color);
    void addTexturedCoords(CoordsBuffer& coords, const Point& offset, const Color& color);
    // UI scale: texture lookups stay this far inside each piece, so an edge that falls between screen pixels
    // never picks the neighbouring image in the atlas (a thin seam through tiled backgrounds)
    void setTexelInset(float inset) { m_texelInset = inset; }

private:
    inline void addRectRaw(float* dest, const Rect& rect)
    {
        dest[0] = dest[4] = dest[6] = rect.left();
        dest[1] = dest[3] = dest[9] = rect.top();
        dest[2] = dest[8] = dest[10] = rect.right() + 1;
        dest[5] = dest[7] = dest[11] = rect.bottom() + 1;
    }
    inline void addColorRaw(const Color& color, int count)
    {
        static float c[4];
        c[0] = color.rF();
        c[1] = color.gF();
        c[2] = color.bF();
        c[3] = color.aF();
        for (int start = m_size * 4, end = (m_size + count) * 4; start < end; start += 4) {
            memcpy(m_color.data() + start, c, 4 * sizeof(float));
        }
    }

    // quads of 6 vertices: move the texture coordinates on a piece's edges inward
    inline void insetQuads(float* src, int vertices)
    {
        if (m_texelInset <= 0.f || vertices % 6 != 0) return;
        for (int q = 0; q < vertices; q += 6) {
            float* v = src + q * 2;
            for (int axis = 0; axis < 2; ++axis) {
                float lo = v[axis], hi = v[axis];
                for (int i = 1; i < 6; ++i) { lo = std::min(lo, v[i * 2 + axis]); hi = std::max(hi, v[i * 2 + axis]); }
                if (hi - lo <= m_texelInset * 2) continue;
                for (int i = 0; i < 6; ++i) {
                    float& c = v[i * 2 + axis];
                    c = (c == lo) ? c + m_texelInset : (c == hi ? c - m_texelInset : c);
                }
            }
        }
    }

    float m_texelInset = 0.f;
    std::vector<float> m_destCoord = std::vector<float>(MAX_SIZE * 2);
    std::vector<float> m_srcCoord = std::vector<float>(MAX_SIZE * 2);
    std::vector<float> m_color = std::vector<float>(MAX_SIZE * 4);
    bool m_bound = false;
    int m_size = 0;
};

extern DrawCache g_drawCache;

#endif
