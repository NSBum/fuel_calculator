-- Fuel Calculator for X-Plane 12 / FlyWithLua NG+
-- Original script by NSBum: https://github.com/NSBum/fuel_calculator
-- Modified by capau: Added kg/lb weight radio buttons,
-- temperature-based Jet A/A-1 density calculation, and "Use OAT" button.

if not SUPPORTS_FLOATING_WINDOWS then
    logMsg("Fuel Calculator: floating windows are not supported by this FlyWithLua version.")
    return
end

local FUEL_CALC_DIR = SCRIPT_DIRECTORY .. "fuel_calculator" .. DIRECTORY_SEPARATOR

local function load_core()
    local core_path = FUEL_CALC_DIR .. "lib" .. DIRECTORY_SEPARATOR .. "core.lua"
    local chunk, load_err = loadfile(core_path)
    if chunk == nil then
        logMsg("Fuel Calculator: failed to load core module: " .. tostring(load_err))
        return nil
    end

    local ok, core = pcall(chunk)
    if not ok then
        logMsg("Fuel Calculator: failed to run core module: " .. tostring(core))
        return nil
    end

    return core
end

local core = load_core()

-- Safely find X-Plane 12 OAT dataref (with legacy fallback)
local oat_dataref = XPLMFindDataRef("sim/weather/aircraft/temperature_ambient_deg_c")
if oat_dataref == nil then
    oat_dataref = XPLMFindDataRef("sim/weather/temperature_ambient_c")
end

local win = nil

local LB_TO_KG = 0.45359237
local KG_TO_LB = 1.0 / LB_TO_KG
local L_PER_USG = 3.785411784

-- Standard Jet A / Jet A-1 reference values
local REF_TEMP_C = 15.0
local REF_DENSITY_KG_L = 0.804
local THERMAL_EXPANSION_COEFF = 0.00083 -- kg/L per °C

local weight_unit = "lb" -- "lb" or "kg"
local trip_fuel_input = "6000"
local onboard_fuel_input = "0"
local fuel_temp_c_input = "15"

local uplift_percent = 0
local uplift_options = {
    { label = "0%",  value = 0.00 },
    { label = "10%", value = 0.10 },
    { label = "12%", value = 0.12 },
    { label = "15%", value = 0.15 }
}

local volume_unit = "L"

local calculated_density_kg_l = nil
local calculated_density_lb_usg = nil
local required_with_uplift_display = nil
local fuel_to_add_display = nil
local volume_to_add = nil
local error_message = ""

local function convert_input_values(target_unit)
    local factor = (target_unit == "kg") and LB_TO_KG or KG_TO_LB

    local trip_val = tonumber(trip_fuel_input)
    if trip_val ~= nil then
        trip_fuel_input = string.format("%.0f", trip_val * factor)
    end

    local onboard_val = tonumber(onboard_fuel_input)
    if onboard_val ~= nil then
        onboard_fuel_input = string.format("%.0f", onboard_val * factor)
    end
end

local function calculate_density_from_temp(temp_c)
    local density_kg_l = REF_DENSITY_KG_L - THERMAL_EXPANSION_COEFF * (temp_c - REF_TEMP_C)
    -- Clamp to reasonable physical limits to avoid division by zero or invalid inputs
    if density_kg_l <= 0.1 then
        return nil, nil
    end
    local density_lb_usg = density_kg_l * KG_TO_LB * L_PER_USG
    return density_kg_l, density_lb_usg
end

local function calculate_fuel_to_add()
    if core == nil then
        error_message = "Calculator core module is not loaded."
        required_with_uplift_display = nil
        fuel_to_add_display = nil
        volume_to_add = nil
        return
    end

    local trip_val = tonumber(trip_fuel_input)
    local onboard_val = tonumber(onboard_fuel_input)
    local temp_c = tonumber(fuel_temp_c_input)

    error_message = ""
    required_with_uplift_display = nil
    fuel_to_add_display = nil
    volume_to_add = nil
    calculated_density_kg_l = nil
    calculated_density_lb_usg = nil

    if temp_c == nil then
        error_message = "Invalid fuel temperature."
        return
    end

    local d_kg_l, d_lb_usg = calculate_density_from_temp(temp_c)
    if d_kg_l == nil then
        error_message = "Fuel temperature out of valid range."
        return
    end

    calculated_density_kg_l = d_kg_l
    calculated_density_lb_usg = d_lb_usg

    -- Convert inputs to lb if the user is working in kg, since core.calculate expects lb
    local trip_lb = (trip_val ~= nil and weight_unit == "kg") and (trip_val * KG_TO_LB) or trip_val
    local onboard_lb = (onboard_val ~= nil and weight_unit == "kg") and (onboard_val * KG_TO_LB) or onboard_val

    local density_for_core = (volume_unit == "USG") and d_lb_usg or d_kg_l

    local result, calc_error = core.calculate(
        trip_lb,
        onboard_lb,
        uplift_percent,
        volume_unit,
        density_for_core
    )

    if result ~= nil then
        local out_factor = (weight_unit == "kg") and LB_TO_KG or 1.0
        required_with_uplift_display = result.required_with_uplift_lb * out_factor
        fuel_to_add_display = result.fuel_to_add_lb * out_factor
        volume_to_add = result.volume_to_add
        error_message = ""
    else
        error_message = calc_error or "Calculation failed."
    end
end
function fuel_calculator_draw_window()
    if core == nil then
        imgui.TextUnformatted("Fuel Calculator failed to load.")
        imgui.TextUnformatted("Check FlyWithLua log for details.")
        return
    end

    imgui.TextUnformatted("Fuel Calculator")
    imgui.Separator()

    -- Top Weight Unit Selection
    imgui.TextUnformatted("Weight unit:")
    local changed_weight_unit = false

    local lb_selected = (weight_unit == "lb")
    local clicked_lb
    clicked_lb, lb_selected = imgui.RadioButton("Pounds (lb)", lb_selected)
    if clicked_lb and weight_unit ~= "lb" then
        weight_unit = "lb"
        convert_input_values("lb")
        changed_weight_unit = true
    end

    imgui.SameLine()

    local kg_selected = (weight_unit == "kg")
    local clicked_kg
    clicked_kg, kg_selected = imgui.RadioButton("Kilograms (kg)", kg_selected)
    if clicked_kg and weight_unit ~= "kg" then
        weight_unit = "kg"
        convert_input_values("kg")
        changed_weight_unit = true
    end

    imgui.Separator()

    -- Fuel Inputs
    imgui.TextUnformatted(string.format("Fuel needed for trip, %s:", weight_unit))
    local changed_trip
    changed_trip, trip_fuel_input = imgui.InputText("##fc_trip_fuel", trip_fuel_input, 32)

    imgui.TextUnformatted(string.format("Fuel currently on board, %s:", weight_unit))
    local changed_onboard
    changed_onboard, onboard_fuel_input = imgui.InputText("##fc_onboard_fuel", onboard_fuel_input, 32)

    imgui.TextUnformatted("Fuel temperature, °C:")
    local changed_temp
    imgui.PushItemWidth(160)
    changed_temp, fuel_temp_c_input = imgui.InputText("##fc_fuel_temp_c", fuel_temp_c_input, 32)
    imgui.PopItemWidth()

    if oat_dataref ~= nil then
        imgui.SameLine()
        if imgui.Button("Use OAT") then
            local oat_c = XPLMGetDataf(oat_dataref)
            fuel_temp_c_input = string.format("%.1f", oat_c)
            changed_temp = true
        end
    end

    if calculated_density_kg_l ~= nil then
        imgui.TextUnformatted(string.format("Calculated density: %.4f kg/L (%.2f lb/USG)", calculated_density_kg_l, calculated_density_lb_usg))
    end

    imgui.Separator()
    imgui.TextUnformatted("Add reserve/uplift to trip fuel:")

    local changed_uplift = false

    for i, option in ipairs(uplift_options) do
        if i > 1 then
            imgui.SameLine()
        end

        local selected = math.abs(uplift_percent - option.value) < 0.0001
        local clicked
        clicked, selected = imgui.RadioButton(option.label, selected)

        if clicked then
            uplift_percent = option.value
            changed_uplift = true
        end
    end

    imgui.Separator()
    imgui.TextUnformatted("Volume unit for output:")

    local changed_vol_unit = false

    local litres_selected = (volume_unit == "L")
    local clicked_l
    clicked_l, litres_selected = imgui.RadioButton("Litres", litres_selected)
    if clicked_l and volume_unit ~= "L" then
        volume_unit = "L"
        changed_vol_unit = true
    end

    imgui.SameLine()

    local gallons_selected = (volume_unit == "USG")
    local clicked_g
    clicked_g, gallons_selected = imgui.RadioButton("US Gallons", gallons_selected)
    if clicked_g and volume_unit ~= "USG" then
        volume_unit = "USG"
        changed_vol_unit = true
    end

    if imgui.Button("Calculate") or changed_weight_unit or changed_trip or changed_onboard or changed_temp or changed_uplift or changed_vol_unit then
        calculate_fuel_to_add()
    end

    imgui.Separator()

    if error_message ~= "" then
        imgui.TextUnformatted(error_message)
    elseif volume_to_add ~= nil then
        imgui.TextUnformatted(string.format("Required trip fuel with uplift: %.0f %s", required_with_uplift_display, weight_unit))
        imgui.TextUnformatted(string.format("Fuel to uplift: %.0f %s", fuel_to_add_display, weight_unit))

        local rounded_volume_to_add = core.round_up_to_nearest_10(volume_to_add)
        if volume_unit == "USG" then
            imgui.TextUnformatted(string.format("US gallons to add: %.0f USG", rounded_volume_to_add))
            imgui.TextUnformatted(string.format("Exact US gallons: %.2f USG", volume_to_add))
        else
            imgui.TextUnformatted(string.format("Litres to add: %.0f L", rounded_volume_to_add))
            imgui.TextUnformatted(string.format("Exact litres: %.2f L", volume_to_add))
        end
    else
        imgui.TextUnformatted("Enter values and press Calculate.")
    end

    imgui.Separator()
    imgui.TextUnformatted("Density Formula (Jet A / A-1):")
    imgui.TextUnformatted("0.804 - 0.00083 * (Temp_C - 15)")
end

function fuel_calculator_on_close(wnd)
    win = nil
end

function fuel_calculator_show_window()
    if win ~= nil then
        local ok, visible = pcall(float_wnd_get_visible, win)
        if ok and visible then
            return
        end
        win = nil
    end

    win = float_wnd_create(430, 460, 1, true)
    float_wnd_set_title(win, "Fuel Calculator")
    float_wnd_set_imgui_builder(win, fuel_calculator_draw_window)
    float_wnd_set_onclose(win, "fuel_calculator_on_close")
end

function fuel_calculator_hide_window()
    if win ~= nil then
        float_wnd_destroy(win)
        win = nil
    end
end

function fuel_calculator_toggle_window()
    if win ~= nil then
        local ok, visible = pcall(float_wnd_get_visible, win)
        if ok and visible then
            fuel_calculator_hide_window()
            return
        end
        win = nil
    end

    fuel_calculator_show_window()
end

add_macro("Fuel Calculator", "fuel_calculator_show_window()")

create_command(
    "FlyWithLua/fuel_calculator/toggle",
    "Toggle Fuel Calculator",
    "fuel_calculator_toggle_window()",
    "",
    ""
)

if core ~= nil then
    calculate_fuel_to_add()
end
