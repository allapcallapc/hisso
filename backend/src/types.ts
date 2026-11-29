export interface ExerciseRow {
  id: number;
  name: string;
}

export interface Bindings {
  DB: D1Database;
  // Shared secret checked on every request - see src/auth.ts. This app has
  // no multi-user auth, just a single owner keeping strangers out (see
  // CLAUDE.md's "Auth model").
  API_PASSPHRASE: string;
}
