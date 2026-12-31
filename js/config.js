// Everything specific to this server lives here.
// Names in double underscores are filled in from local.env by bundle.py, so no home address is in git.
window.ffStarted = true;
window.FF = {
  VERSION: window.ffVersion || '1.3.0',
  // Home network only, never the away address. The app only uses an address whose server ID matches, so a
  // sign-in token is never sent to some other machine that happens to have that IP.
  // The public build (build.sh --public) has none of these: there the TV asks for an address, see js/server.js.
  SERVERS: ['http://__JELLYFIN_HOST__:8096'],
  SERVER_ID: '__JELLYFIN_SERVER_ID__',
  SIGN_IN_ADDRESS: '__JELLYFIN_HOST__:8096',
  // Small page that lets YouTube trailers play behind the media bar (see server/README).
  TRAILER_PAGE: 'http://__JELLYFIN_HOST__:8099/trailer.html',
  // Coming back to the app after this long asks "Who's watching?" again.
  REASK_AFTER_MS: 5 * 60 * 1000
};
