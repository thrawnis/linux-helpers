// Put one spacer before the launcher and one after the task icons.
panels().forEach(function (panel) {
    if (panel.formFactor !== "horizontal") return;
    var widgets = panel.widgets();
    function ids(types) {
        return widgets.filter(function (w) { return types.indexOf(w.type) !== -1; })
            .map(function (w) { return w.id; });
    }
    var spacers = ids(["org.kde.plasma.panelspacer"]).slice(-2);
    var launcher = ids(["org.kde.plasma.kickoff", "org.kde.plasma.kicker", "org.kde.plasma.kickerdash"]);
    var tasks = ids(["org.kde.plasma.icontasks", "org.kde.plasma.taskmanager"]);
    if (spacers.length < 2 || !launcher.length || !tasks.length) return;

    panel.currentConfigGroup = ["General"];
    var order = String(panel.readConfig("AppletOrder", "")).split(";").filter(Boolean).map(Number);
    widgets.forEach(function (w) { if (order.indexOf(w.id) === -1) order.push(w.id); });
    order = order.filter(function (id) { return spacers.indexOf(id) === -1; });
    order.splice(order.indexOf(launcher[0]), 0, spacers[0]);
    order.splice(order.indexOf(tasks[tasks.length - 1]) + 1, 0, spacers[1]);
    panel.writeConfig("AppletOrder", order.join(";"));
    panel.reloadConfig();
});
