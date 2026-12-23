/* Each display can replace either face's shared settings independently.
 * A face stores only differences from heritage, including inside an override.
 * An explicit empty face uses heritage; an absent face inherits. */
var expanded = {
    weather: true, tray: true, paseo: true, dnd: false, awake: false,
    wifi: true, bluetooth: true, battery: true, inbox: true, mixer: true,
    system: true, recorder: true, power: true
};
var rest = { weather: false, battery: false, paseo: true, dnd: false, awake: false };

function own(object, key) {
    return Object.prototype.hasOwnProperty.call(object, key);
}

function record(value) {
    return value !== null && typeof value === "object" && !Array.isArray(value);
}

function defaults(face) {
    return face === "expanded" ? expanded : face === "rest" ? rest : null;
}

function read(layout, face) {
    var base = defaults(face);
    var raw = record(layout) && own(layout, face) ? layout[face] : null;
    if (!base || !record(raw))
        return null;
    var result = {};
    var valid = false;
    Object.keys(base).forEach(function(key) {
        if (own(raw, key) && typeof raw[key] === "boolean") {
            valid = true;
            if (raw[key] !== base[key])
                result[key] = raw[key];
        }
    });
    return valid || Object.keys(raw).length === 0 ? result : null;
}

function resolve(shared, override, face) {
    return Object.assign({}, defaults(face), read(override, face) || read(shared, face));
}

function replace(layout, face, value) {
    var next = {};
    ["expanded", "rest"].forEach(function(name) {
        var entry = name === face ? value : read(layout, name);
        if (entry !== null)
            next[name] = entry;
    });
    return Object.keys(next).length > 0 ? next : null;
}

function set(shared, override, perOutput, face, key, value) {
    var layout = perOutput ? override : shared;
    var base = defaults(face);
    if (!base || !own(base, key) || typeof value !== "boolean")
        return layout;
    var current = resolve(shared, perOutput ? override : null, face);
    if (current[key] === value)
        return layout;
    current[key] = value;
    var sparse = {};
    Object.keys(base).forEach(function(id) {
        if (current[id] !== base[id])
            sparse[id] = current[id];
    });
    return replace(layout, face, perOutput || Object.keys(sparse).length ? sparse : null);
}

function reset(layout, face) {
    return defaults(face) ? replace(layout, face, null) : layout;
}

if (typeof module !== "undefined" && module.exports)
    module.exports = { read, resolve, set, reset };
