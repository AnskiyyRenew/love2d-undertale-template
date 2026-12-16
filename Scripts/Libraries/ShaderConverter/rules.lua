--- Uniform, sampler and rewrite tables shared by both shader sources.

local rules = {}

rules.CHANNEL_COUNT = 4
rules.DEFAULT_NOISE_SIZE = 256
rules.AUDIO_IMAGE_WIDTH = 512
rules.AUDIO_IMAGE_HEIGHT = 2

rules.SOURCES = { "shadertoy", "fragcoord" }

---@type table[]
rules.UNIFORMS = {
    { source = "shadertoy", token = "iTime", extern = "extern number iTime;" },
    { source = "shadertoy", token = "iTimeDelta", extern = "extern number iTimeDelta;" },
    { source = "shadertoy", token = "iResolution", extern = "extern vec3 iResolution;" },
    { source = "shadertoy", token = "iMouse", extern = "extern vec4 iMouse;" },
    { source = "shadertoy", token = "iFrame", extern = "extern int iFrame;" },
    {
        source = "shadertoy",
        token = "iChannelResolution",
        extern = "extern vec3 iChannelResolution0;\nextern vec3 iChannelResolution1;\nextern vec3 iChannelResolution2;\nextern vec3 iChannelResolution3;",
    },

    { source = "fragcoord", token = "u_resolution", extern = "extern vec2 u_resolution;" },
    { source = "fragcoord", token = "u_time", extern = "extern number u_time;" },
    { source = "fragcoord", token = "u_time_delta", extern = "extern number u_time_delta;" },
    { source = "fragcoord", token = "u_frame", extern = "extern int u_frame;" },
    { source = "fragcoord", token = "u_mouse", extern = "extern vec4 u_mouse;" },
    { source = "fragcoord", token = "u_drag", extern = "extern vec2 u_drag;" },
    { source = "fragcoord", token = "u_scroll", extern = "extern number u_scroll;" },
    { source = "fragcoord", token = "u_date", extern = "extern vec4 u_date;" },
    { source = "fragcoord", token = "u_refresh_rate", extern = "extern number u_refresh_rate;" },
    { source = "fragcoord", token = "u_color_gamut", extern = "extern int u_color_gamut;" },
    { source = "fragcoord", token = "u_recursion", extern = "extern int u_recursion;" },
    { source = "fragcoord", token = "u_max_recursion", extern = "extern int u_max_recursion;" },
    { source = "fragcoord", token = "u_camera_pos", extern = "extern vec3 u_camera_pos;" },
    { source = "fragcoord", token = "u_camera_dir", extern = "extern vec3 u_camera_dir;" },
    { source = "fragcoord", token = "u_camera_view", extern = "extern mat4 u_camera_view;" },
}

---@type table[]
rules.SAMPLERS = {
    { source = "fragcoord", token = "u_audio", extern = "extern Image u_audio;" },
    { source = "fragcoord", token = "u_keyboard", extern = "extern Image u_keyboard;" },
    { source = "fragcoord", token = "u_webcam", extern = "extern Image u_webcam;" },
    { source = "fragcoord", token = "u_main", extern = "extern Image u_main;" },
}

---@type table[]
rules.CLEANUP = {
    { pattern = "#version[^\n]*\n", replacement = "" },
    { pattern = "precision%s+%w+%s+%w+%s*;", replacement = "" },
    { pattern = "out%s+vec4%s+fragColor%s*;", replacement = "" },
    { pattern = "iChannelResolution%[(%d)%]", replacement = "iChannelResolution%1" },
}

return rules
