// Metal-Kernels für Phase 3 („Seascape“): Stapel-Ebenen, Differenz-/Quellansicht, Himmelsvorschlag.
// Wird an `Shaders.source` angehängt.

enum SeascapeShaders {
    static let source = #"""

// ---------------------------------------------------------------- Stapel

// mode 0 = Mittelwert (Σ rgb·a, Σ a), 1 = Maximum, 2 = Minimum (je Kanal, nur abgedeckte Pixel).
kernel void stackAccumulate(texture2d<float, access::read>       src [[texture(0)]],
                            texture2d<float, access::read_write> acc [[texture(1)]],
                            constant int &mode [[buffer(0)]],
                            uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= acc.get_width() || gid.y >= acc.get_height()) return;
    float4 c = src.read(gid);
    float4 a = acc.read(gid);
    if (mode == 0) { acc.write(a + float4(c.rgb * c.a, c.a), gid); return; }
    if (c.a < 0.5) return;
    if (a.a < 0.5) { acc.write(float4(c.rgb, 1.0), gid); return; }
    acc.write(float4(mode == 1 ? max(a.rgb, c.rgb) : min(a.rgb, c.rgb), 1.0), gid);
}

kernel void stackResolve(texture2d<float, access::read>  acc [[texture(0)]],
                         texture2d<float, access::write> dst [[texture(1)]],
                         constant int &mode [[buffer(0)]],
                         uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    float4 a = acc.read(gid);
    if (mode == 0) { dst.write(a.a > 1e-3 ? float4(a.rgb / a.a, 1.0) : float4(0.0), gid); return; }
    dst.write(a.a > 0.5 ? float4(a.rgb, 1.0) : float4(0.0), gid);
}

// Median je Kanal über alle abgedeckten Aufnahmen (höchstens 48).
kernel void stackMedian(texture2d_array<float, access::read> frames [[texture(0)]],
                        texture2d<float, access::write>      dst    [[texture(1)]],
                        constant int &n [[buffer(0)]],
                        uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    float r[48], g[48], b[48];
    int k = 0;
    for (int i = 0; i < n && i < 48; i++) {
        float4 c = frames.read(gid, uint(i));
        if (c.a < 0.5) continue;
        // Einfügen, sortiert je Kanal
        int j = k;
        while (j > 0 && r[j - 1] > c.r) { r[j] = r[j - 1]; j--; } r[j] = c.r;
        j = k;
        while (j > 0 && g[j - 1] > c.g) { g[j] = g[j - 1]; j--; } g[j] = c.g;
        j = k;
        while (j > 0 && b[j - 1] > c.b) { b[j] = b[j - 1]; j--; } b[j] = c.b;
        k++;
    }
    if (k == 0) { dst.write(float4(0.0), gid); return; }
    int h = k / 2;
    float3 m = (k & 1) != 0 ? float3(r[h], g[h], b[h])
                            : 0.5 * (float3(r[h - 1], g[h - 1], b[h - 1]) + float3(r[h], g[h], b[h]));
    dst.write(float4(m, 1.0), gid);
}

// ---------------------------------------------------------------- Ansichten

// Differenz zur Ausrichtungskontrolle: |unten − Ebene| im Gamma-Raum, verstärkt. Deckungsgleich = schwarz.
kernel void diffView(texture2d<float, access::read_write> acc   [[texture(0)]],
                     texture2d<float, access::read>       layer [[texture(1)]],
                     constant float &gain [[buffer(0)]],
                     uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= acc.get_width() || gid.y >= acc.get_height()) return;
    float4 l = layer.read(gid);
    float3 a = pow(clamp(acc.read(gid).rgb, 0.0, 1.0), 1.0 / 2.2);
    float3 b = pow(clamp(l.rgb, 0.0, 1.0), 1.0 / 2.2);
    float3 d = clamp(abs(a - b) * gain, 0.0, 1.0);
    // Außerhalb der Ebene leicht blau markieren.
    float3 o = l.a > 0.5 ? d : float3(0.0, 0.0, 0.25);
    acc.write(float4(pow(o, 2.2), 1.0), gid);
}

// Ebene allein zeigen (Quelle des Momentpinsels), außerhalb der Abdeckung dunkelgrau.
kernel void sourceView(texture2d<float, access::read>  layer [[texture(0)]],
                       texture2d<float, access::write> dst   [[texture(1)]],
                       uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    float4 l = layer.read(gid);
    dst.write(float4(l.a > 0.5 ? l.rgb : float3(0.02), 1.0), gid);
}

// ---------------------------------------------------------------- Masken

// m *= f (f wird bilinear auf die Größe von m skaliert).
kernel void maskMultiply(texture2d<float, access::read_write> m [[texture(0)]],
                         texture2d<float, access::sample>     f [[texture(1)]],
                         uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= m.get_width() || gid.y >= m.get_height()) return;
    constexpr sampler lin(coord::normalized, filter::linear, address::clamp_to_edge);
    float2 uv = (float2(gid) + 0.5) / float2(m.get_width(), m.get_height());
    m.write(float4(m.read(gid).r * clamp(f.sample(lin, uv).r, 0.0, 1.0)), gid);
}
"""#
}
