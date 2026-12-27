// Give each horizontal panel two flexible spacers.
panels().forEach(function (panel) {
    if (panel.formFactor !== "horizontal") return;
    var have = panel.widgets("org.kde.plasma.panelspacer").length;
    for (var i = have; i < 2; i++) panel.addWidget("org.kde.plasma.panelspacer");
});
