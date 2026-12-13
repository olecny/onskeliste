// Supabase project for Ønskelista (see OPPSETT.md). Both values are public by design:
// the tables are closed, and the page can only call the password-checked wish_* functions.
// NEVER put the service_role / secret key here.
window.ONSKE_CONFIG = {
  url: '', // https://<project-ref>.supabase.co
  anonKey: '', // Project Settings → API Keys → anon public / publishable
};
