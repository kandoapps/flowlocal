// Живой шёлк капсулы - узор «Мрамор» (выбран 05.12, Материалы/flowlocal-mockup-pill-silk.html).
// Освещение и цвета - из шейдера SilkBackground дизайн-системы «Шёлк»;
// своя только высота ткани H: складки, которые текут друг в друга.
#include <metal_stdlib>
using namespace metal;

// Фазы времени приходят уже свёрнутыми в [0, 2π) и посчитанными в Double:
// если передавать сюда растущий t, через сутки Float теряет точность, и ткань
// рассыпается на полосы и квадраты. sin/cos периодичны - свёрнутая фаза даёт
// тот же узор, но точность не зависит от того, сколько приложение работает.
static float silkHeight(float2 p, float4 phase) {
    float2 q = p;
    q += 0.6 * float2(sin(q.y * 1.3 + phase.x), cos(q.x * 1.1 - phase.y));
    q += 0.4 * float2(sin(q.y * 2.3 - phase.z), cos(q.x * 2.0 - phase.w));
    return sin(q.x * 1.6 + q.y * 0.8) * 0.5 + sin(q.y * 2.4) * 0.2;
}

[[ stitchable ]] half4 silkMarble(float2 position, half4 color, float2 size, float4 phase) {
    const float fold = 1.0;
    const float3 cBase = float3(0.0, 0.2, 0.902);     // кобальт #0033E6
    // Тень светлее, чем у фона «Шёлка» (#00061A): в маленькой капсуле почти
    // чёрные складки читались как дыры - капсула казалась прозрачной.
    const float3 cShadow = float3(0.0, 0.06, 0.32);   // тень #000F52
    const float3 cLight = float3(0.616, 0.714, 1.0);  // блик #9DB6FF
    // Как gl_FragCoord: начало снизу, высота капсулы = 2 единицы.
    float2 p = float2(position.x, size.y - position.y) / size.y * 2.0 * fold;
    float e = 0.004;
    float3 n = normalize(float3(silkHeight(p - float2(e, 0), phase) - silkHeight(p + float2(e, 0), phase),
                                silkHeight(p - float2(0, e), phase) - silkHeight(p + float2(0, e), phase),
                                e * 3.0));
    float3 L = normalize(float3(-0.6, 0.6, 0.6));
    float3 V = float3(0, 0, 1);
    float df = max(dot(n, L), 0.0);
    float sp = pow(max(dot(reflect(-L, n), V), 0.0), 40.0);
    float an = pow(max(dot(normalize(L + V), n), 0.0), 6.0);
    float3 c = mix(cShadow, cBase * 1.05, clamp(df, 0.0, 1.0)) + cLight * sp * 0.75 + cBase * an * 0.25;
    c = pow(min(c, float3(1.0)), float3(0.9));
    return half4(half3(c), 1.0);
}
