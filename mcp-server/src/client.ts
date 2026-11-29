/// The only place in this package that makes network calls - every
/// operation here is a single HTTP request to the Hisso backend (a
/// Cloudflare Worker, see ../backend/src/index.ts for the routes), the
/// same REST API the Flutter app's ExerciseService talks to (see
/// ../lib/services/exercise_service.dart, which this mirrors). This
/// package never touches D1/Cloudflare directly.

export interface Exercise {
  id: number;
  name: string;
}

export class HissoApiError extends Error {
  constructor(
    message: string,
    readonly status: number,
  ) {
    super(message);
    this.name = 'HissoApiError';
  }
}

export interface HissoClientConfig {
  backendUrl: string;
  passphrase: string;
  fetchImpl?: typeof fetch;
}

export class HissoClient {
  private readonly baseUrl: string;
  private readonly passphrase: string;
  private readonly fetchImpl: typeof fetch;

  constructor(config: HissoClientConfig) {
    this.baseUrl = config.backendUrl.endsWith('/')
      ? config.backendUrl.slice(0, -1)
      : config.backendUrl;
    this.passphrase = config.passphrase;
    // Cloudflare Workers' global fetch throws "Illegal invocation" if
    // called detached from globalThis - bind it explicitly (Node doesn't
    // care, so this only shows up under the real Workers runtime).
    this.fetchImpl = config.fetchImpl ?? fetch.bind(globalThis);
  }

  private get headers(): Record<string, string> {
    return {
      Authorization: `Bearer ${this.passphrase}`,
      'Content-Type': 'application/json',
    };
  }

  private async errorMessage(response: Response, fallback: string): Promise<string> {
    try {
      const body = (await response.clone().json()) as unknown;
      if (body && typeof body === 'object' && 'error' in body && typeof body.error === 'string') {
        return body.error;
      }
    } catch {
      // Not JSON - fall through to the generic message.
    }
    // Includes the request URL/status/body so a misconfigured BACKEND_URL
    // (or a Cloudflare-edge page that isn't from our own code) is visible
    // directly in the tool error.
    let bodyText = '';
    try {
      bodyText = (await response.clone().text()).slice(0, 300);
    } catch {
      // Body already consumed or unreadable - omit it.
    }
    return `${fallback} (${response.status} from ${response.url}) body=${JSON.stringify(bodyText)}`;
  }

  /** Verifies the URL/passphrase actually reach a Hisso backend. */
  async health(): Promise<boolean> {
    try {
      const response = await this.fetchImpl(`${this.baseUrl}/health`, { headers: this.headers });
      return response.status === 200;
    } catch {
      return false;
    }
  }

  /** Every exercise, sorted by name. */
  async listExercises(): Promise<Exercise[]> {
    const response = await this.fetchImpl(`${this.baseUrl}/exercises`, { headers: this.headers });
    if (!response.ok) {
      throw new HissoApiError(await this.errorMessage(response, 'Could not load exercises.'), response.status);
    }
    return (await response.json()) as Exercise[];
  }

  /** Adds an exercise and returns it with its new id. */
  async addExercise(name: string): Promise<Exercise> {
    const response = await this.fetchImpl(`${this.baseUrl}/exercises`, {
      method: 'POST',
      headers: this.headers,
      body: JSON.stringify({ name }),
    });
    if (!response.ok) {
      throw new HissoApiError(await this.errorMessage(response, 'Could not add the exercise.'), response.status);
    }
    return (await response.json()) as Exercise;
  }
}
