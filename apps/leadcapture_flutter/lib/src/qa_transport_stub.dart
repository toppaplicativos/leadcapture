// The isolated web harness separately denies requests outside the local
// fixture. No native HttpClient exists in a browser compilation.
void restrictQaTransport(Uri origin) {}
