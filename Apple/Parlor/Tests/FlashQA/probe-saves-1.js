const sleep = (ms) => new Promise(r => setTimeout(r, ms));
await sleep(38000);
return { keys: Object.keys(localStorage), values: Object.fromEntries(Object.keys(localStorage).map(k => [k, localStorage.getItem(k)])) };
