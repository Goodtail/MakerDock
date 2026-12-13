const assert = require("node:assert/strict");
const fs = require("node:fs");
const vm = require("node:vm");
const opened = [];
class Anchor { click() { opened.push(this.href); } }
let listener;
const context = vm.createContext({ window: {open: url => opened.push(url)}, HTMLAnchorElement: Anchor,
  document: {addEventListener: (_, fn) => listener = fn, createElement: () => new Anchor()},
  location: {href: "https://makerworld.com/ko/models/1635998-storage-box-gridfinity#profileId-1728274"},
  URL, TextEncoder, performance });
for (const file of ["shared.js","bridge.js"]) vm.runInContext(fs.readFileSync(__dirname+"/../ChromeExtension/"+file,"utf8"),context);
const click = () => listener({isTrusted:true, composedPath:()=>[],target:{}});
const asset = "https://makerworld.bblmw.com/model/a.3mf?version=2&value=1%2B2";
const anchor = new Anchor();
anchor.href = "bambustudioopen://" + encodeURIComponent(asset + "&name=Storage Box.3mf");
anchor.click();
assert.equal(opened.pop(),anchor.href);
click();
anchor.click();
const routed = new URL(opened.pop());
assert.equal(routed.host,"chrome");
assert.equal(routed.protocol,"makerdock:");
assert.equal(routed.searchParams.get("profile"),context.location.href);
assert.equal(routed.searchParams.get("name"),"Storage Box.3mf");
assert.equal(routed.searchParams.get("url"),asset);
click();
context.window.open(anchor.href);
assert.match(opened.pop(),/^makerdock:\/\/chrome/);
click();
anchor.href = anchor.href.replace("makerworld.bblmw.com","example.com");
anchor.click();
assert.equal(opened.pop(),anchor.href);
console.log("Chrome handoff passed");
