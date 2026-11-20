// 13.11: погода от движка Mariner для своих шейдеров (рельеф, растения, камни).
// Движок говорит, мокнет ли и заметает ли поверхность сверху: WETNESS и SNOW (G4 / G4b, Environment.wetness / snow —
// раздаёт TerraWeather), под укрытием сверху — нет (OVERHEAD_COVER, G1: карта сверху видит крыши, мосты, кроны).
// Материал показывает это по своим настройкам (пористость, плёнка, лужи — в самом шейдере) и добавляет свои источники
// поверх — max: берег, влажность почвы, пещера и влажный воздух, брызги (принудительно мокрый). Так пещера под
// укрытием (движок: сухо) остаётся мокрой, если её делает мокрой материал.
// Только внутри fragment() — встроенные доступны только там. Без движка — 0: мокрость и снег целиком на униформах
// материала (TerraWeather раздаёт их сам, как раньше).
// Варианты шейдера — TerraEngine.e16_shader: определения TERRA_G1 / TERRA_G4 / TERRA_G4B по сборке.

#ifdef TERRA_G1
#define TERRA_SKY_OPEN (1.0 - OVERHEAD_COVER)
#else
#define TERRA_SKY_OPEN 1.0
#endif

#ifdef TERRA_G4
#define TERRA_SKY_WET (WETNESS * TERRA_SKY_OPEN)
#else
#define TERRA_SKY_WET 0.0
#endif

#ifdef TERRA_G4B
#define TERRA_SKY_SNOW (SNOW * TERRA_SKY_OPEN)
#else
#define TERRA_SKY_SNOW 0.0
#endif
