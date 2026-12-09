return { keys: Object.keys(localStorage), values: Object.fromEntries(Object.keys(localStorage).map(k => [k, localStorage.getItem(k)])) };
