/** Friendly names for onboard UCM endpoints. Other devices keep their descriptions. */
function label(name, fallback, aliases) {
    if (aliases && Object.prototype.hasOwnProperty.call(aliases, name))
        return aliases[name];
    if (!/^alsa_(input|output)\.pci-/.test(name))
        return fallback;
    const profile = /(?:\.|__)HiFi__(Speaker|Headphones|Mic1|Mic2|HDMI[0-9]+)__(sink|source)$/.exec(name);
    if (!profile)
        return fallback;
    const port = profile[1];
    if (profile[2] === "sink") {
        if (port === "Speaker")
            return "Built-in speakers";
        if (port === "Headphones")
            return "Wired headphones";
        if (/^HDMI/.test(port))
            return "HDMI / DisplayPort " + port.slice(4);
    }
    // Mic1/Mic2 vary between codecs; metadata, not the ordinal, identifies them.
    if (profile[2] === "source" && /Digital Microphone/i.test(fallback))
        return "Built-in microphone";
    if (profile[2] === "source" && /Headset Microphone/i.test(fallback))
        return "Headset microphone";
    return fallback;
}

function visible(name, effectiveDefault, preferredDefault, disconnected) {
    return name === effectiveDefault || name === preferredDefault || disconnected.indexOf(name) < 0;
}
