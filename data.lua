data:extend{
  {
    type="sprite",name="railweaver-button",filename="__railweaver__/graphics/icons/railweaver-button.png",
    size=80,scale=0.5,flags={"gui-icon"}
  },
  {
    type="custom-input",name="railweaver-toggle",key_sequence="CONTROL + SHIFT + R",
    consuming="none"
  },
  {
    type="shortcut",name="railweaver-toggle",action="lua",toggleable=true,
    associated_control_input="railweaver-toggle",icon="__railweaver__/graphics/icons/railweaver-shortcut.png",
    icon_size=64,small_icon="__railweaver__/graphics/icons/railweaver-shortcut-small.png",small_icon_size=48
  }
}
