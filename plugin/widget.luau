--!nonstrict
-- Bar widget: a small keyboard glyph that toggles the Hotkey Helper panel.

function update()
  barWidget.setGlyph("keyboard")
  barWidget.setTooltip("Hotkey Helper")
end

function onClick()
  noctalia.togglePanel("necrqum/hotkeys:panel")
end
