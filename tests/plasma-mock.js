// Runs the centering scripts against a stand-in for Plasma's scripting API.
const fs = require("fs");
const dir = process.argv[2];
let next = 10;
const widgets = [];
const config = {};
function widget(type) { return { id: next++, type: "org.kde.plasma." + type }; }
["kickoff", "pager", "icontasks", "marginsseparator", "systemtray", "digitalclock"]
    .forEach(t => widgets.push(widget(t)));
const panel = {
    formFactor: "horizontal",
    widgets: type => widgets.filter(w => !type || w.type === type),
    addWidget: type => widgets.push(widget(type.replace("org.kde.plasma.", ""))),
    readConfig: (key, fallback) => config[key] === undefined ? fallback : config[key],
    writeConfig: (key, value) => { config[key] = value; },
    reloadConfig: () => {},
};
const run = name => new Function("panels", fs.readFileSync(dir + "/" + name, "utf8"))(() => [panel]);
const layout = () => config.AppletOrder.split(";")
    .map(id => widgets.find(w => w.id === Number(id)).type.split(".").pop()).join(" ");
const want = "panelspacer kickoff pager icontasks panelspacer marginsseparator systemtray digitalclock";
for (let pass = 1; pass <= 2; pass++) {   // running twice must not add more spacers
    run("plasma-center-add.js");
    run("plasma-center-order.js");
    if (layout() !== want) { console.error("pass " + pass + ": " + layout()); process.exit(1); }
}
