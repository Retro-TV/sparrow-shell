/** Paseo projects the sampled rate from reset minus duration, not from refresh time. */
function tone(window, report, now) {
    if (!window || !report || (report.status !== "available" && report.lastKnown !== true))
        return "unknown";
    const sampledAt = Date.parse(report.forecastAt);
    const fetchedAt = Date.parse(report.fetchedAt);
    const resetAt = Date.parse(window.resetsAt);
    const used = window.paceUsedPct;
    if (!Number.isFinite(fetchedAt) || fetchedAt > now || now - fetchedAt > 900000
            || resetAt <= now || typeof used !== "number" || !Number.isFinite(used) || used < 0)
        return "unknown";
    // A genuinely sampled untouched quota is good even before a window has
    // accrued enough time for a useful forecast, or if its reset is omitted.
    if (used === 0)
        return "onTrack";
    if (!Number.isFinite(sampledAt) || sampledAt > now)
        return "unknown";
    if (used >= 100)
        return "danger";
    const forecast = Date.parse(window.runsOutAt);
    if (Number.isFinite(forecast) && (!Number.isFinite(resetAt) || forecast < resetAt))
        return "danger";
    const duration = 1000 * (window.durationSeconds || 0);
    const elapsed = sampledAt - (resetAt - duration);
    const minimum = Math.max(60000, Math.min(0.01 * duration, 3600000));
    if (!Number.isFinite(elapsed) || sampledAt >= resetAt || elapsed < minimum)
        return "unknown";
    const consumption = used * duration;
    return consumption > 100 * elapsed ? "danger" : consumption >= 90 * elapsed ? "warning" : "onTrack";
}

/** Fresh known remaining quota is independent of whether pace can be estimated. */
function remainingValue(window, report, now) {
    if (!window || !report || (report.status !== "available" && report.lastKnown !== true))
        return -1;
    const fetchedAt = Date.parse(report.fetchedAt);
    const resetAt = Date.parse(window.resetsAt);
    const used = window.paceUsedPct;
    return Number.isFinite(fetchedAt) && fetchedAt <= now && now - fetchedAt <= 900000
            && !(resetAt <= now) && typeof used === "number" && Number.isFinite(used)
            && used >= 0 && used <= 100 ? 100 - used : -1;
}

function remainingBand(remaining) {
    if (!Number.isFinite(remaining) || remaining < 0 || remaining > 100)
        return "unknown";
    if (remaining >= 65)
        return "green";
    if (remaining >= 35)
        return "yellow";
    if (remaining >= 15)
        return "orange";
    return "red";
}

/** Saturated meter colors with darker inks for light surfaces. */
function remainingColor(band, light, neutral, danger) {
    if (band === "green")
        return light ? "#00532f" : "#55c989";
    if (band === "yellow")
        return light ? "#705400" : "#e5c668";
    if (band === "orange")
        return light ? "#843f00" : "#f5a344";
    if (band === "red")
        return danger;
    return neutral;
}

/** Warn only about a current, supportable exhaustion forecast, not an unknown,
 * early, stale or merely exhausted reading. Keep Paseo's strict >100 boundary.
 */
function overPace(window, report, now) {
    if (!window || !report || report.status !== "available"
            || remainingValue(window, report, now) < 0 || window.paceUsedPct === 0
            || tone(window, report, now) !== "danger")
        return false;
    const sampledAt = Date.parse(report.forecastAt);
    const resetAt = Date.parse(window.resetsAt);
    if (!Number.isFinite(sampledAt) || sampledAt > now || !Number.isFinite(resetAt)
            || sampledAt >= resetAt)
        return false;
    const forecast = Date.parse(window.runsOutAt);
    if (Number.isFinite(forecast) && forecast < resetAt)
        return true;
    const duration = 1000 * (window.durationSeconds || 0);
    const elapsed = sampledAt - (resetAt - duration);
    const minimum = Math.max(60000, Math.min(0.01 * duration, 3600000));
    return Number.isFinite(elapsed) && elapsed >= minimum
            && window.paceUsedPct * duration > 100 * elapsed;
}

function warningColor(light) {
    return light ? "#843f00" : "#f5a344";
}
