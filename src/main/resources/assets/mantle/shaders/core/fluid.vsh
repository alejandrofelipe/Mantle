#version 330
#extension GL_ARB_separate_shader_objects : require

#include <minecraft:fog.glsl>
#include <minecraft:dynamictransforms.glsl>
#include <minecraft:projection.glsl>

// 26.3: shaders compile to SPIR-V: #include replaces #moj_import, every stage input/output needs a location (attributes in the order of the
// vertex format, POSITION_COLOR_TEX_LIGHTMAP)
layout(location = 0) in vec3 Position;
layout(location = 1) in vec4 Color;
layout(location = 2) in vec2 UV0;
layout(location = 3) in ivec2 UV2;

layout(location = 0) out float sphericalVertexDistance;
layout(location = 1) out float cylindricalVertexDistance;
layout(location = 2) out vec4 vertexColor;
layout(location = 3) out vec2 texCoord0;
layout(location = 4) out vec2 texCoord2;

void main() {
    // 1.21.6: matrices and fog moved to the DynamicTransforms/Projection/Fog uniform blocks; fog shape is gone,
    // vanilla now blends a spherical environmental fog with a cylindrical render distance fog
    vec3 pos = Position + ModelOffset;
    gl_Position = ProjMat * ModelViewMat * vec4(pos, 1.0);

    sphericalVertexDistance = fog_spherical_distance(pos);
    cylindricalVertexDistance = fog_cylindrical_distance(pos);
    vertexColor = Color;
    texCoord0 = UV0;
    texCoord2 = vec2(UV2);
}
