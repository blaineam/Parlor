// Key and pointer injection through parlorPlayer, the same calls Swift makes for a controller. Fixed Mole: the mole is always in the first burrow.
const sleep = (ms) => new Promise(r => setTimeout(r, ms));
const seen = [];
const p = document.querySelector("ruffle-player");
for (const type of ["keydown", "keyup"]) p.addEventListener(type, (e) => seen.push(type + ":" + e.key), true);
const cv = p.shadowRoot.querySelector("canvas");
const pe = []; for (const type of ["pointerdown", "pointerup", "mousedown", "mouseup", "pointermove", "mousemove"]) cv.addEventListener(type, (e) => { if (!pe.includes(type)) pe.push(type); }, true);
parlorPlayer.pointerMove(0.5, 0.5, true); await sleep(100);
parlorPlayer.pointerButton(true); await sleep(80); parlorPlayer.pointerButton(false);   // click to start the round
await sleep(600);
parlorPlayer.pointerMove(110 / 550, 140 / 400, true);   // over the first burrow (stage 550x400; letterbox makes this approximate)
for (let i = 0; i < 12; i++) { parlorPlayer.key("Space", true); await sleep(60); parlorPlayer.key("Space", false); await sleep(250); }
return { keyEventsSeenOnPlayer: seen.slice(0, 6), pointerEventTypesOnCanvas: pe, focused: document.activeElement && document.activeElement.tagName };
