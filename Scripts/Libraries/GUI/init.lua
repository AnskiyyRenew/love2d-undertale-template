--- GUI - UNDERTALE-style GUI library
---@class GUIModule
---@field primitives table Drawing primitives such as drawWindow and drawRect.
---@field Window GUI.Window
---@field Label GUI.Label
---@field Button GUI.Button
---@field Slider GUI.Slider
---@field TextInput GUI.TextInput
---@field Dropdown GUI.Dropdown
---@field Input table
---@field COLORS table

local GUI = {}

local path = (...):match("(.-)[^%.]+$")
GUI.primitives  = require(path .. "GUI.primitives")
GUI.Window      = require(path .. "GUI.window")
GUI.Label       = require(path .. "GUI.label")
GUI.Button      = require(path .. "GUI.button")
GUI.Slider      = require(path .. "GUI.slider")
GUI.TextInput   = require(path .. "GUI.textinput")
GUI.Dropdown    = require(path .. "GUI.dropdown")
GUI.Input       = require(path .. "GUI.input")

GUI.COLORS = GUI.primitives.COLORS

return GUI
