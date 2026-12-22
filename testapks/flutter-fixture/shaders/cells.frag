#version 460 core
#include <flutter/runtime_effect.glsl>
// A 4x4 grid of flat cells: red is 80 * column, green is 80 * row, blue is the uniform, so a check can name every
// colour it expects and a flipped or scaled coordinate shows.
uniform vec2 uSize;
uniform float uBlue;
out vec4 fragColor;
void main() {
  vec2 cell = floor(FlutterFragCoord().xy / uSize * 4.0);
  fragColor = vec4(cell * 80.0 / 255.0, uBlue, 1.0);
}
