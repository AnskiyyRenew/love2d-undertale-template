--- Test scene for a project shaped like fragcoord.xyz: a Common tab shared by two passes.
local scene = {}

local shader = ImportFile("ShaderConverter")

local common = [[
uniform float u_scale; //2.0, [0.5, 8.0]

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }

float sdBox(vec2 p, vec2 b) {
    vec2 d = abs(p) - b;
    return length(max(d, 0.0)) + min(max(d.x, d.y), 0.0);
}
]]

local buffer = [[
void main()
{
    vec2 p = (gl_FragCoord.xy * 2.0 - u_resolution.xy) / min(u_resolution.x, u_resolution.y);
    float edge = 1.0 - smoothstep(0.0, 0.02, sdBox(p * u_scale, vec2(0.45)));
    fragColor = vec4(vec3(edge) * vec3(0.4, 0.9, 0.6) + hash(gl_FragCoord.xy) * 0.08, 1.0);
}
]]

local mainPass = [[
void main()
{
    vec2 uv = gl_FragCoord.xy / u_resolution.xy;
    vec3 box = texture(u_pass1, uv).rgb;
    vec3 back = texture(u_main, uv).rgb * 0.94;
    fragColor = vec4(max(box, back), 1.0);
}
]]

local proj = shader.newProject(common)
proj:addPass("buffer", buffer)
proj:addPass("main", mainPass)

--- Advances every pass clock.
---@param dt number Delta time in seconds.
function scene.update(dt)
    proj:update(dt)
end

--- Draws the last pass, which reads u_pass1 and its own previous frame.
function scene.draw()
    proj:draw()
end

--- Releases the canvases and shaders owned by the project.
function scene.clear()
    proj:unload()
    Layers.clear()
end

return scene
