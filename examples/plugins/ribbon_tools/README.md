# Ribbon tools

Select this folder as the development plugin in a host supporting Ribbon API 1.
The Design tools tab demonstrates split buttons, stacked buttons and a pulldown.
Wall inspection appears when walls are selected. The wall commands create native
geometry using the regular parameter form and support the host's undo.

`ribbon.toml` supplies the layout, `main.lua` implements the model commands and
`locales` supplies English and Simplified Chinese labels. The ordinary manifest
button also works in hosts without the ribbon extension.

Run the model command tests with `ccad plugins test examples/plugins/ribbon_tools`.
See `docs/ribbon-plugins.zh-CN.md` in the host source for the versioned contract
and upstream upgrade procedure.
