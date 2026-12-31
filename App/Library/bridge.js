// The page talks to the app through messages. Files come from the app as well, see LibraryFiles.swift.
const port = window.webkit?.messageHandlers?.library;
const listeners = {};

/** Tells the app something. */
export const send = (type, data = {}) => port?.postMessage({ type, ...data });
/** Handles a message from the app. */
export const on = (type, listener) => (listeners[type] = listener);
/** Address of a file that belongs to a tape: video, still, photo or design. */
export const address = (kind, id, query = '') => `/${kind}/${encodeURIComponent(id)}${query}`;

window.tapeglow = { receive: message => listeners[message.type]?.(message) };
