#include <flutter/runtime_effect.glsl>
precision highp float;

uniform vec2 uSize;
uniform float uEffect;
uniform sampler2D uTex;
out vec4 fragColor;

vec3 T(vec2 p) {
  p = clamp(p, 0.0, 1.0);
  return texture(uTex, p).rgb;
}

float lum(vec3 c) { return dot(c, vec3(0.299, 0.587, 0.114)); }

vec3 blur(vec2 p, vec2 d) {
  vec3 s = vec3(0.0);
  for (int x = -2; x <= 2; x++)
    for (int y = -2; y <= 2; y++)
      s += T(p + vec2(float(x), float(y)) * d);
  return s / 25.0;
}

float edge(vec2 p, vec2 d) {
  float x = lum(T(p + vec2(d.x, 0.0))) - lum(T(p - vec2(d.x, 0.0)));
  float y = lum(T(p + vec2(0.0, d.y))) - lum(T(p - vec2(0.0, d.y)));
  return length(vec2(x, y));
}

vec3 heat(float v) {
  if (v < 0.25) return mix(vec3(0,0,0.4), vec3(0.3,0,0.8), v * 4.0);
  if (v < 0.5) return mix(vec3(0.3,0,0.8), vec3(1,0,0.2), (v - 0.25) * 4.0);
  if (v < 0.75) return mix(vec3(1,0,0.2), vec3(1,0.8,0), (v - 0.5) * 4.0);
  return mix(vec3(1,0.8,0), vec3(1), (v - 0.75) * 4.0);
}

void main() {
  vec2 uv = FlutterFragCoord().xy / uSize;
  int e = int(uEffect + 0.5);
  vec2 asp = vec2(1.0, uSize.y / uSize.x);
  vec2 q = (uv - 0.5) * asp;
  float r = length(q);
  vec2 px = 0.003 / asp;
  vec2 p = uv;

  // Bozma efektleri: koordinati degistir
  if (e == 9 && r < 0.45) q *= mix(0.45, 1.0, smoothstep(0.0, 0.45, r));
  if (e == 10 && r < 0.45) q *= mix(1.8, 1.0, smoothstep(0.0, 0.45, r));
  if (e == 11 && r < 0.5) {
    float a = pow(1.0 - r / 0.5, 2.0) * 3.5;
    q = mat2(cos(a), sin(a), -sin(a), cos(a)) * q;
  }
  if (e == 12) q *= pow(max(r, 0.001) / 0.5, 0.5);
  if (e == 14 && r > 0.25) q *= 0.25 / r;
  if (e == 15) q *= 0.5 + r * r * 2.0;
  if (e == 16) q = sign(q) * pow(abs(q) * 2.0, vec2(1.6)) * 0.5;
  if (e == 17) {
    float s = 6.2831853 / 8.0;
    float a = abs(mod(atan(q.y, q.x), s) - s * 0.5);
    q = vec2(cos(a), sin(a)) * r;
  }
  p = q / asp + 0.5;
  if (e == 13 && p.x > 0.5) p.x = 1.0 - p.x;
  if (e == 18) p = fract(p * 2.0);
  if (e == 19) p = (floor(p * asp * 60.0) + 0.5) / 60.0 / asp;
  if (e == 21) p.x += sin(p.y * 30.0) * 0.025;

  vec3 c = T(p);
  float l = lum(c);

  // Renk efektleri
  if (e == 1) c = vec3(l) * vec3(1.2, 1.0, 0.75);
  if (e == 2) c = vec3(smoothstep(0.05, 0.95, l));
  if (e == 3) c = 1.0 - (1.0 - c) * (1.0 - blur(p, px * 3.0) * 0.7);
  if (e == 4) {
    c = floor(blur(p, px * 0.7) * 5.0 + 0.5) / 5.0;
    c *= 1.0 - smoothstep(0.1, 0.25, edge(p, px));
  }
  if (e == 5) {
    float h = fract(sin(dot(floor(uv * asp * 300.0), vec2(12.9, 78.2))) * 43758.5);
    c = mix(vec3(1.0), c, 0.55 + h * 0.35) - edge(p, px) * 1.2;
  }
  if (e == 6) c = heat(lum(blur(p, px)));
  if (e == 7) c = vec3(pow(1.0 - l, 1.5)) * vec3(0.8, 0.95, 1.15);
  if (e == 8) {
    vec2 cell = floor(uv * 2.0);
    float v = lum(T(fract(uv * 2.0)));
    float k = cell.x + cell.y * 2.0;
    vec3 a = k < 0.5 ? vec3(0.1,0.1,0.6) : k < 1.5 ? vec3(0.6,0,0.4)
           : k < 2.5 ? vec3(0,0.4,0.3) : vec3(0.5,0.1,0);
    c = v < 0.33 ? a : v < 0.66 ? a.brg + 0.3 : vec3(1.0, 0.9, 0.3) - a * 0.3;
  }
  if (e == 20) c = 1.0 - c;
  if (e == 22) c = vec3(0.1, 1.0, 0.8) * edge(p, px) * 4.0 + c * 0.15;
  if (e == 23) c = mix(c, vec3(l) * vec3(1.1, 0.95, 0.8), 0.5)
                   * (1.0 - smoothstep(0.35, 0.95, r));
  if (e == 24) c = vec3(T(p + vec2(0.02, 0)).r, c.g, T(p - vec2(0.02, 0)).b);

  fragColor = vec4(clamp(c, 0.0, 1.0), 1.0);
}
