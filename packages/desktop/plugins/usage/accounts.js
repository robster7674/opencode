// The same amounts drive the provider header and its rows in View usage.
const limits = require("./limits");

function amount(I18n, a) {
    if (a.kind === "percent") {
        return { percent: a.percent, label: I18n.T("usage.go.used", { percent: Math.round(a.percent) }) };
    }
    const money = a.kind === "money";
    const used = money ? a.spent : a.used;
    const format = (n) => money ? limits.money(I18n, n, true) : `${I18n.Number(n)} ${a.unit}`;
    if (a.limit == null) {
        return { percent: null, label: format(used) };
    }
    return {
        percent: a.limit > 0 ? Math.min(100, 100 * used / a.limit) : 100,
        label: I18n.T("usage.budget.spentOf", { spent: format(used), limit: format(a.limit) }),
    };
}

// `mode` is the user's choice: "providers" (headings only), "models" (headings and model rows) or "off".
function meters(I18n, accounts, mode) {
    if (mode === "off") return [];
    const best = new Map();
    for (const account of accounts) {
        for (const limit of account.limits) {
            // A cap on one model must never mark the whole provider as blocked.
            if (limit.models != null) continue;
            const value = amount(I18n, limit.amount);
            if (value.percent == null) continue;
            for (const providerId of limit.providers || account.providers) {
                const prev = best.get(providerId);
                if (prev && (prev.critical !== limit.limited ? prev.critical : prev.percent >= value.percent)) continue;
                best.set(providerId, {
                    providerId,
                    label: `${limit.name} · ${value.label}`,
                    critical: limit.limited,
                    percent: value.percent,
                    rows: mode === "models",
                });
            }
        }
    }
    return Array.from(best.values());
}

// Keeps Console's model-specific spend, actions and Go popover. Older servers expose only /limits.
// A failing Console must not hide another provider's subscription. Resolves to `{ info }` (info is null when
// signed out of Console) or null when nothing could be read.
async function readUsage(Server, directory, includeAccounts, timeout) {
    const get = (name) => Server.RequestAsync("GET",
        `/api/experimental/usage/${name}?location%5Bdirectory%5D=${Server.EncodeUri(directory)}`,
        null, { timeout });
    const [res, other] = await Promise.all([get("limits"), includeAccounts ? get("accounts") : null]);
    const info = res.ok ? limits.parseInfo(res.json) : null;
    const rows = other?.ok ? other.json?.data ?? other.json : null;
    const accounts = Array.isArray(rows) ? rows.filter((a) =>
        a && Array.isArray(a.providers) && Array.isArray(a.limits) &&
        (!info || (a.id !== "opencode" && a.id !== "opencode-go"))
    ) : [];
    if (info) return { info: { ...info, accounts } };
    if (accounts.length) return { info: { accounts, budgets: [], go: null } };
    if (limits.isSignedOutResponse(res)) return { info: null };
    return null;
}

module.exports = { amount, meters, readUsage };