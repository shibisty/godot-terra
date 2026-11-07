// Затон (ЗП) -> сетка для Terra: треугольники террейна (шейдеры levels\<уровень>_*) сверху, клетка cell м.
// По клетке: наибольшая высота, номер шейдера террейна, маска (RGBA, билинейно), цвет террейна.
// uv маски и цвета - сквозная по уровню (a·x + b·z + c, наименьшие квадраты по вершинам - как build_level_heightmap).
// Выход: <out>.json (размеры, угол, шейдеры) + <out>_h.f32, <out>_s.u8, <out>_m.rgba, <out>_c.rgba.
#include "LevelSource.h"
#include "TextureSource.h"

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <map>
#include <string>
#include <vector>

using namespace xray::assets;

static bool read_file(const std::string& p, std::vector<u8>& out)
{
    std::ifstream f(p, std::ios::binary);
    if (!f)
        return false;
    out.assign(std::istreambuf_iterator<char>(f), {});
    return true;
}

struct Tex
{
    u32 w{}, h{};
    std::vector<u8> rgba;
    bool load(const std::string& p)
    {
        std::vector<u8> dds;
        if (!read_file(p, dds))
            return false;
        DdsInfo info;
        DdsMip mip;
        std::string e;
        if (!parse_dds({ dds.data(), dds.size() }, info, e) || !dds_mip({ dds.data(), dds.size() }, info, 0, mip) ||
            !decode_mip(info, mip, rgba, e))
        {
            std::fprintf(stderr, "dds %s: %s\n", p.c_str(), e.c_str());
            return false;
        }
        w = mip.width;
        h = mip.height;
        return true;
    }
    void sample(float u, float v, float out[4]) const // билинейно, края - зажаты
    {
        const float x = u * w - 0.5f, y = v * h - 0.5f;
        const int x0 = int(std::floor(x)), y0 = int(std::floor(y));
        const float fx = x - x0, fy = y - y0;
        for (int c = 0; c < 4; ++c)
            out[c] = 0.f;
        for (int j = 0; j < 2; ++j)
            for (int i = 0; i < 2; ++i)
            {
                const int xi = std::clamp(x0 + i, 0, int(w) - 1), yi = std::clamp(y0 + j, 0, int(h) - 1);
                const float k = (i ? fx : 1 - fx) * (j ? fy : 1 - fy);
                const u8* q = &rgba[(size_t(yi) * w + xi) * 4];
                for (int c = 0; c < 4; ++c)
                    out[c] += k * q[c];
            }
    }
};

int main(int argc, char** argv)
{
    if (argc < 6)
    {
        std::fprintf(stderr, "zaton_export <level dir> <color.dds> <mask.dds> <out prefix> <cell m>\n");
        return 1;
    }
    const std::string dir = argv[1];
    const float cell = float(std::atof(argv[5]));
    std::vector<u8> lf, gf;
    if (!read_file(dir + "/level", lf) || !read_file(dir + "/level.geom", gf))
    {
        std::fprintf(stderr, "no level / level.geom\n");
        return 1;
    }
    Level level;
    Geometry geom;
    std::string err;
    if (!parse_level({ lf.data(), lf.size() }, level, err) || !parse_geometry({ gf.data(), gf.size() }, geom, err))
    {
        std::fprintf(stderr, "parse: %s\n", err.c_str());
        return 1;
    }
    Tex color, mask;
    if (!color.load(argv[2]) || !mask.load(argv[3]))
        return 1;
    std::printf("color %ux%u, mask %ux%u\n", color.w, color.h, mask.w, mask.h);
    // шейдеры террейна
    std::map<u16, int> shader_id; // шейдер уровня -> 1.. (0 - нет земли)
    std::vector<std::string> names;
    struct Tri
    {
        float p[3][3];
        float uv[3][2];
        u8 s;
    };
    std::vector<Tri> tris;
    float bmin[3] = { 1e30f, 1e30f, 1e30f }, bmax[3] = { -1e30f, -1e30f, -1e30f };
    for (const Visual& v : level.visuals)
    {
        if (v.shader >= level.shaders.size() || (v.type != VT_NORMAL && v.type != VT_PROGRESSIVE))
            continue;
        const std::string& ss = level.shaders[v.shader];
        const std::string engine = ss.substr(0, ss.find('/'));
        if (engine.rfind("levels\\", 0) != 0)
            continue;
        SourceWindow sw;
        if (!source_window(v, geom, nullptr, sw))
            continue;
        auto it = shader_id.find(v.shader);
        if (it == shader_id.end())
        {
            names.push_back(engine);
            it = shader_id.emplace(v.shader, int(names.size())).first;
        }
        const GeomWindow& w = sw.window;
        const VertexBuffer& vb = geom.vb[w.vb];
        const std::vector<u16>& ib = geom.ib[w.ib];
        for (u32 k = 0; k + 2 < w.icount; k += 3)
        {
            Tri t{};
            bool ok = true;
            for (int j = 0; j < 3 && ok; ++j)
            {
                const u16 i = ib[w.ibase + k + j];
                ok = i < w.vcount;
                if (!ok)
                    break;
                vertex_position(vb, w.vbase + i, t.p[j]);
                if (!vertex_uv(vb, w.vbase + i, 1.f, t.uv[j]))
                    t.uv[j][0] = t.uv[j][1] = 0.f;
                for (int a = 0; a < 3; ++a)
                    bmin[a] = std::min(bmin[a], t.p[j][a]), bmax[a] = std::max(bmax[a], t.p[j][a]);
            }
            if (!ok)
                continue;
            t.s = u8(it->second);
            tris.push_back(t);
        }
    }
    std::printf("terrain tris %zu, box x %.2f..%.2f y %.2f..%.2f z %.2f..%.2f\n", tris.size(), bmin[0], bmax[0], bmin[1],
        bmax[1], bmin[2], bmax[2]);
    // сквозная uv
    double S[3][3]{}, Su[3]{}, Sv[3]{};
    for (const Tri& t : tris)
        for (int j = 0; j < 3; ++j)
        {
            const double r[3] = { t.p[j][0], t.p[j][2], 1.0 };
            for (int a = 0; a < 3; ++a)
            {
                for (int b = 0; b < 3; ++b)
                    S[a][b] += r[a] * r[b];
                Su[a] += r[a] * t.uv[j][0];
                Sv[a] += r[a] * t.uv[j][1];
            }
        }
    const auto det3 = [](const double m[3][3]) {
        return m[0][0] * (m[1][1] * m[2][2] - m[1][2] * m[2][1]) - m[0][1] * (m[1][0] * m[2][2] - m[1][2] * m[2][0]) +
            m[0][2] * (m[1][0] * m[2][1] - m[1][1] * m[2][0]);
    };
    const auto solve = [&](const double rhs[3], double out[3]) {
        const double d = det3(S);
        for (int k = 0; k < 3; ++k)
        {
            double m[3][3];
            std::memcpy(m, S, sizeof(m));
            for (int a = 0; a < 3; ++a)
                m[a][k] = rhs[a];
            out[k] = det3(m) / d;
        }
    };
    double fu[3], fv[3];
    solve(Su, fu);
    solve(Sv, fv);
    // невязка - насколько uv вершин действительно сквозная
    double res = 0;
    size_t nres = 0;
    for (const Tri& t : tris)
        for (int j = 0; j < 3; ++j)
        {
            const double u = fu[0] * t.p[j][0] + fu[1] * t.p[j][2] + fu[2], v = fv[0] * t.p[j][0] + fv[1] * t.p[j][2] + fv[2];
            res += (u - t.uv[j][0]) * (u - t.uv[j][0]) + (v - t.uv[j][1]) * (v - t.uv[j][1]);
            ++nres;
        }
    std::printf("uv = %.6g x + %.6g z + %.6g;  v = %.6g x + %.6g z + %.6g;  rms %.4g\n", fu[0], fu[1], fu[2], fv[0], fv[1],
        fv[2], std::sqrt(res / std::max<size_t>(1, nres)));
    double umin = 1e30, umax = -1e30, vmin = 1e30, vmax = -1e30;
    for (int c = 0; c < 4; ++c)
    {
        const double x = (c & 1) ? bmax[0] : bmin[0], z = (c & 2) ? bmax[2] : bmin[2];
        const double u = fu[0] * x + fu[1] * z + fu[2], v = fv[0] * x + fv[1] * z + fv[2];
        umin = std::min(umin, u), umax = std::max(umax, u), vmin = std::min(vmin, v), vmax = std::max(vmax, v);
    }
    const bool unit = umin >= -0.05 && umax <= 1.05 && vmin >= -0.05 && vmax <= 1.05;
    if (unit)
        umin = vmin = 0.0, umax = vmax = 1.0;
    std::printf("uv range u %.4f..%.4f v %.4f..%.4f%s\n", umin, umax, vmin, vmax, unit ? " (unit)" : "");
    // сетка: угол на целых cell
    const double x0 = std::floor(bmin[0] / cell) * cell, z0 = std::floor(bmin[2] / cell) * cell;
    const u32 W = u32(std::ceil((bmax[0] - x0) / cell)) + 1, H = u32(std::ceil((bmax[2] - z0) / cell)) + 1;
    std::vector<float> height(size_t(W) * H, -1e30f);
    std::vector<u8> shader(size_t(W) * H, 0), m4(size_t(W) * H * 4, 0), c4(size_t(W) * H * 4, 0);
    std::vector<float> slope(size_t(W) * H, 0.f);
    for (const Tri& t : tris)
    {
        const float xmin = std::min({ t.p[0][0], t.p[1][0], t.p[2][0] }), xmax = std::max({ t.p[0][0], t.p[1][0], t.p[2][0] });
        const float zmin = std::min({ t.p[0][2], t.p[1][2], t.p[2][2] }), zmax = std::max({ t.p[0][2], t.p[1][2], t.p[2][2] });
        const int cx0 = std::max(0, int(std::ceil((xmin - x0) / cell)));
        const int cx1 = std::min(int(W) - 1, int(std::floor((xmax - x0) / cell)));
        const int cz0 = std::max(0, int(std::ceil((zmin - z0) / cell)));
        const int cz1 = std::min(int(H) - 1, int(std::floor((zmax - z0) / cell)));
        const float ax = t.p[0][0], az = t.p[0][2];
        const float e1x = t.p[1][0] - ax, e1z = t.p[1][2] - az, e2x = t.p[2][0] - ax, e2z = t.p[2][2] - az;
        const float det = e1x * e2z - e2x * e1z;
        if (std::fabs(det) < 1e-8f)
            continue;
        for (int cz = cz0; cz <= cz1; ++cz)
            for (int cx = cx0; cx <= cx1; ++cx)
            {
                // отсчёт - в узле сетки (как у тайлов Terra), не в центре клетки
                const double wx = x0 + double(cx) * cell, wz = z0 + double(cz) * cell;
                const float px = float(wx - ax), pz = float(wz - az);
                const float b1 = (px * e2z - e2x * pz) / det, b2 = (e1x * pz - px * e1z) / det, b0 = 1.f - b1 - b2;
                if (b0 < -1e-4f || b1 < -1e-4f || b2 < -1e-4f)
                    continue;
                const float y = b0 * t.p[0][1] + b1 * t.p[1][1] + b2 * t.p[2][1];
                const size_t c = size_t(cz) * W + cx;
                if (y <= height[c])
                    continue;
                height[c] = y;
                shader[c] = t.s;
                const float u = float((fu[0] * wx + fu[1] * wz + fu[2] - umin) / (umax - umin));
                const float v = float((fv[0] * wx + fv[1] * wz + fv[2] - vmin) / (vmax - vmin));
                float q[4];
                mask.sample(u, v, q);
                for (int k = 0; k < 4; ++k)
                    m4[c * 4 + k] = u8(std::lround(std::clamp(q[k], 0.f, 255.f)));
                color.sample(u, v, q);
                for (int k = 0; k < 3; ++k)
                    c4[c * 4 + k] = u8(std::lround(std::clamp(q[k], 0.f, 255.f)));
                c4[c * 4 + 3] = 255;
            }
    }
    size_t covered = 0;
    float hmin = 1e30f, hmax = -1e30f;
    for (float y : height)
        if (y > -1e29f)
            ++covered, hmin = std::min(hmin, y), hmax = std::max(hmax, y);
    std::printf("grid %ux%u cell %.3f, corner %.3f %.3f, covered %.1f%%, height %.2f..%.2f\n", W, H, cell, x0, z0,
        100.0 * covered / (double(W) * H), hmin, hmax);
    // level.cform: вода (высота поверхности), стволы и кусты (число треугольников по центрам), асфальт и бетон
    // статики у земли (дороги, плиты не из террейна), застройка (твёрдое выше земли - дыры террейна под домами)
    std::vector<float> water(size_t(W) * H, -1e30f), road(size_t(W) * H, -1e30f), built(size_t(W) * H, -1e30f);
    std::vector<u8> road_k(size_t(W) * H, 0);
    std::vector<u16> trunk(size_t(W) * H, 0), bush(size_t(W) * H, 0);
    if (argc >= 7)
    {
        int mcls[0x4000]{};
        if (FILE* mf = std::fopen(argv[6], "r"))
        {
            int id, c;
            char nm[256];
            while (std::fscanf(mf, "%d %d %255s", &id, &c, nm) == 3)
                if (id >= 0 && id < 0x4000)
                    mcls[id] = c;
            std::fclose(mf);
        }
        std::vector<u8> cf;
        read_file(dir + "/level.cform", cf);
        u32 hdr[3];
        std::memcpy(hdr, cf.data(), 12);
        const float* V = reinterpret_cast<const float*>(cf.data() + 36);
        const u32* T = reinterpret_cast<const u32*>(cf.data() + 36 + size_t(hdr[1]) * 12);
        size_t nwater = 0;
        for (u32 f = 0; f < hdr[2]; ++f)
        {
            const u32* tt = T + size_t(f) * 4;
            const int c = mcls[tt[3] & 0x3fff];
            const float* p[3] = { V + tt[0] * 3, V + tt[1] * 3, V + tt[2] * 3 };
            if (c == 2 || c == 3)
            {
                const double cx = (p[0][0] + p[1][0] + p[2][0]) / 3, cz = (p[0][2] + p[1][2] + p[2][2]) / 3;
                const int ix = int(std::lround((cx - x0) / cell)), iz = int(std::lround((cz - z0) / cell));
                if (ix >= 0 && iz >= 0 && ix < int(W) && iz < int(H))
                {
                    u16& k = (c == 2 ? trunk : bush)[size_t(iz) * W + ix];
                    k = u16(std::min(65535, k + 1));
                }
                continue;
            }
            if (c == 4 || c == 7) // земля (террейн и так есть), служебные пандусы
                continue;
            // нормаль: только обращённое вверх (вода, дорога, крыша / пол); застройка - любое твёрдое
            const float e1[3] = { p[1][0] - p[0][0], p[1][1] - p[0][1], p[1][2] - p[0][2] };
            const float e2[3] = { p[2][0] - p[0][0], p[2][1] - p[0][1], p[2][2] - p[0][2] };
            const float ny = e1[2] * e2[0] - e1[0] * e2[2];
            const float nl = std::sqrt(std::pow(e1[1] * e2[2] - e1[2] * e2[1], 2.f) + ny * ny +
                std::pow(e1[0] * e2[1] - e1[1] * e2[0], 2.f));
            const bool up = nl > 1e-9f && std::fabs(ny) / nl > 0.7f;
            const float xmin = std::min({ p[0][0], p[1][0], p[2][0] }), xmax = std::max({ p[0][0], p[1][0], p[2][0] });
            const float zmin = std::min({ p[0][2], p[1][2], p[2][2] }), zmax = std::max({ p[0][2], p[1][2], p[2][2] });
            const int cx0 = std::max(0, int(std::ceil((xmin - x0) / cell))), cx1 = std::min(int(W) - 1, int(std::floor((xmax - x0) / cell)));
            const int cz0 = std::max(0, int(std::ceil((zmin - z0) / cell))), cz1 = std::min(int(H) - 1, int(std::floor((zmax - z0) / cell)));
            const float ax = p[0][0], az = p[0][2];
            const float e1x = e1[0], e1z = e1[2], e2x = e2[0], e2z = e2[2];
            const float det = e1x * e2z - e2x * e1z;
            if (std::fabs(det) < 1e-8f)
                continue;
            for (int cz = cz0; cz <= cz1; ++cz)
                for (int cx = cx0; cx <= cx1; ++cx)
                {
                    const float px = float(x0 + double(cx) * cell - ax), pz = float(z0 + double(cz) * cell - az);
                    const float b1 = (px * e2z - e2x * pz) / det, b2 = (e1x * pz - px * e1z) / det, b0 = 1.f - b1 - b2;
                    if (b0 < -1e-4f || b1 < -1e-4f || b2 < -1e-4f)
                        continue;
                    const float y = b0 * p[0][1] + b1 * p[1][1] + b2 * p[2][1];
                    const size_t i = size_t(cz) * W + cx;
                    if (c == 1)
                    {
                        if (up && y > water[i])
                            water[i] = y, ++nwater;
                        continue;
                    }
                    const float g = height[i];
                    if ((c == 5 || c == 6) && up && (g < -1e29f || std::fabs(y - g) < 0.6f) && y > road[i])
                    {
                        road[i] = y;
                        road_k[i] = u8(c == 5 ? 1 : 2);
                        continue;
                    }
                    if (y > built[i] && (g < -1e29f || y > g + 0.6f))
                        built[i] = y;
                }
        }
        std::printf("cform: %u tris, water cells %zu\n", hdr[2], nwater);
    }
    const std::string out = argv[4];
    // деревья (и кусты-деревья): экземпляры VT_TREE_*, матрица и шейдер (текстура -> порода)
    {
        std::ofstream tf(out + "_trees.txt");
        size_t nt = 0;
        for (const Visual& v : level.visuals)
        {
            if (!(v.type == VT_TREE_ST || v.type == VT_TREE_PM) || !v.has_tree_xform)
                continue;
            const float* m = v.tree_xform;
            std::string sh = v.shader < level.shaders.size() ? level.shaders[v.shader] : "";
            for (char& ch : sh)
                if (ch == ' ')
                    ch = '_';
            tf << m[12] << ' ' << m[13] << ' ' << m[14] << ' ' << tree_scale(v) << ' ' << std::atan2(m[8], m[10]) << ' '
               << (v.box[4] - v.box[1]) << ' ' << sh << '\n';
            ++nt;
        }
        std::printf("trees: %zu\n", nt);
    }
    std::ofstream(out + "_w.f32", std::ios::binary).write((const char*)water.data(), water.size() * 4);
    std::ofstream(out + "_r.f32", std::ios::binary).write((const char*)road.data(), road.size() * 4);
    std::ofstream(out + "_rk.u8", std::ios::binary).write((const char*)road_k.data(), road_k.size());
    std::ofstream(out + "_b.f32", std::ios::binary).write((const char*)built.data(), built.size() * 4);
    std::ofstream(out + "_t.u16", std::ios::binary).write((const char*)trunk.data(), trunk.size() * 2);
    std::ofstream(out + "_k.u16", std::ios::binary).write((const char*)bush.data(), bush.size() * 2);
    std::ofstream(out + "_h.f32", std::ios::binary).write((const char*)height.data(), height.size() * 4);
    std::ofstream(out + "_s.u8", std::ios::binary).write((const char*)shader.data(), shader.size());
    std::ofstream(out + "_m.rgba", std::ios::binary).write((const char*)m4.data(), m4.size());
    std::ofstream(out + "_c.rgba", std::ios::binary).write((const char*)c4.data(), c4.size());
    std::ofstream js(out + ".json");
    js << "{\"w\": " << W << ", \"h\": " << H << ", \"cell\": " << cell << ", \"x0\": " << x0 << ", \"z0\": " << z0
       << ", \"hmin\": " << hmin << ", \"hmax\": " << hmax << ", \"uv\": [" << fu[0] << ", " << fu[1] << ", " << fu[2] << ", "
       << fv[0] << ", " << fv[1] << ", " << fv[2] << "], \"uv_range\": [" << umin << ", " << umax << ", " << vmin << ", "
       << vmax << "], \"shaders\": [\"\"";
    for (auto& n : names)
    {
        std::string e;
        for (char ch : n)
            e += ch == '\\' ? std::string("\\\\") : std::string(1, ch);
        js << ", \"" << e << "\"";
    }
    js << "]}\n";
    return 0;
}
