local Players      = game:GetService("Players")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")

local LocalPlayer = Players.LocalPlayer
local PlayerGui   = LocalPlayer:WaitForChild("PlayerGui")

local ScreenFlashUtils = {}

local FLASH_TRANSPARENCY = 0.4
local HOLD_DURATION      = 0.3
local FADE_DURATION      = 0.35

local function playFlash(color, soundName)
    local gui          = Instance.new("ScreenGui")
    gui.Name           = "ScreenFlash"
    gui.ResetOnSpawn   = false
    gui.IgnoreGuiInset = true
    gui.DisplayOrder   = 200
    gui.Parent         = PlayerGui

    local frame                  = Instance.new("Frame")
    frame.Size                   = UDim2.new(1, 0, 1, 0)
    frame.BackgroundColor3       = color
    frame.BackgroundTransparency = FLASH_TRANSPARENCY
    frame.BorderSizePixel        = 0
    frame.Parent                 = gui

    local sfx   = SoundService:FindFirstChild("SFX")
    local sound = sfx and sfx:FindFirstChild(soundName)
    if sound then sound:Play() end

    task.delay(HOLD_DURATION, function()
        if not gui.Parent then return end
        TweenService:Create(frame, TweenInfo.new(FADE_DURATION), {
            BackgroundTransparency = 1,
        }):Play()
        task.delay(FADE_DURATION, function()
            gui:Destroy()
        end)
    end)
end

function ScreenFlashUtils.playGreen()
    playFlash(Color3.fromRGB(0, 220, 80), "FlashGreen")
end

function ScreenFlashUtils.playRed()
    playFlash(Color3.fromRGB(220, 50, 50), "FlashRed")
end

return ScreenFlashUtils
