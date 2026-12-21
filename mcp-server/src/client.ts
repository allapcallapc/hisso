/// The only place in this package that makes network calls - every
/// operation here is a single HTTP request to the Hisso backend (a
/// Cloudflare Worker, see ../backend/src/index.ts for the routes), the
/// same REST API the Flutter app's HissoService talks to (see
/// ../lib/services/hisso_service.dart). This package never touches
/// D1/Cloudflare directly.

export type EquipmentKind = 'handle' | 'plate' | 'dumbbell';
export type Holding = 'balanced' | 'stack' | 'pair';
export type SetStatus = 'up' | 'keep' | 'down';

/** One kind of physical piece the user owns. */
export interface EquipmentInput {
  kind: EquipmentKind;
  /** Handles only. */
  name?: string;
  weight: number;
  count?: number;
  /** Plates only: the handle ids it goes on; [] = every handle, and loose. */
  fits?: number[];
}

export interface Equipment extends Required<EquipmentInput> {
  id: number;
}

export interface ExerciseInput {
  name: string;
  sets?: number;
  targetReps?: string;
  notes?: string;
  rest?: string;
  holding?: Holding;
  equipmentId?: number | null;
  garminCount?: 1 | 2;
  startWeight?: number | null;
}

export interface WorkoutInput {
  name: string;
  position?: number;
  notes?: string;
  /** A URL that opens this workout in another app or site; '' = none. */
  link?: string;
  /** The rotation it belongs to (e.g. "Upper"); '' = none. */
  rotation?: string;
  exercises: ExerciseInput[];
}

export interface Workout {
  id: number;
  name: string;
  position: number;
  notes: string;
  link: string;
  rotation: string;
  exercises: Array<Required<ExerciseInput> & { id: number; position: number }>;
}

export interface PastSession {
  sessionId: number;
  workoutName: string;
  date: string;
  /**
   * equipmentId: the handle; holding/pieces: how it was built (null =
   * logged before builds were recorded; pieces null = typed by hand).
   */
  sets: Array<{
    setNumber: number;
    load: number;
    status: SetStatus;
    equipmentId: number | null;
    holding: Holding | null;
    pieces: number[] | null;
  }>;
}

export interface WorkoutPlan {
  workout: Omit<Workout, 'exercises'>;
  exercises: unknown[];
}

export interface LoggedExercise {
  name: string;
  lastDate: string;
  sessions: number;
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

  /** One request; parsed JSON on success, HissoApiError otherwise. */
  private async request<T>(method: string, path: string, fallback: string, body?: unknown): Promise<T> {
    const response = await this.fetchImpl(`${this.baseUrl}${path}`, {
      method,
      headers: this.headers,
      body: body === undefined ? undefined : JSON.stringify(body),
    });
    if (!response.ok) {
      throw new HissoApiError(await this.errorMessage(response, fallback), response.status);
    }
    return response.status === 204 ? (undefined as T) : ((await response.json()) as T);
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

  listEquipment(): Promise<Equipment[]> {
    return this.request('GET', '/equipment', 'Could not load equipment.');
  }

  /** Creates the equipment, or replaces it when `id` is given. */
  saveEquipment(input: EquipmentInput, id?: number): Promise<Equipment> {
    return id === undefined
      ? this.request('POST', '/equipment', 'Could not add the equipment.', input)
      : this.request('PUT', `/equipment/${id}`, 'Could not update the equipment.', input);
  }

  deleteEquipment(id: number): Promise<void> {
    return this.request('DELETE', `/equipment/${id}`, 'Could not delete the equipment.');
  }

  listWorkouts(): Promise<Workout[]> {
    return this.request('GET', '/workouts', 'Could not load workouts.');
  }

  /** Creates the workout, or replaces it (exercises included) when `id` is given. */
  saveWorkout(input: WorkoutInput, id?: number): Promise<Workout> {
    return id === undefined
      ? this.request('POST', '/workouts', 'Could not add the workout.', input)
      : this.request('PUT', `/workouts/${id}`, 'Could not update the workout.', input);
  }

  deleteWorkout(id: number): Promise<void> {
    return this.request('DELETE', `/workouts/${id}`, 'Could not delete the workout.');
  }

  /**
   * A workout's plan (suggested weights), or the next workout: in `rotation`
   * when given, else across every workout as one rotation.
   */
  getPlan(workoutId?: number, rotation?: string): Promise<WorkoutPlan> {
    if (workoutId !== undefined) {
      return this.request('GET', `/workouts/${workoutId}/plan`, 'Could not load the workout plan.');
    }
    const query = rotation === undefined ? '' : `?${new URLSearchParams({ rotation })}`;
    return this.request('GET', `/plan/next${query}`, 'Could not load the next workout.');
  }

  listLoggedExercises(): Promise<LoggedExercise[]> {
    return this.request('GET', '/history/exercises', 'Could not load history.');
  }

  getHistory(exercise: string, limit?: number): Promise<PastSession[]> {
    const params = new URLSearchParams({ exercise });
    if (limit !== undefined) params.set('limit', String(limit));
    return this.request('GET', `/history?${params}`, 'Could not load history.');
  }
}
