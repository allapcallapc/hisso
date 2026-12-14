// The inventory the tests build from: the user's own home gym.
import type { Item } from "../src/loads";

const handle = (id: number, name: string, weight: number, count = 1): Item => ({
  id,
  kind: "handle",
  name,
  weight,
  count,
  fits: [],
});
const plate = (id: number, weight: number, count: number, fits: number[] = []): Item => ({
  id,
  kind: "plate",
  name: "",
  weight,
  count,
  fits,
});
const dumbbell = (id: number, weight: number, count = 2): Item => ({
  id,
  kind: "dumbbell",
  name: "",
  weight,
  count,
  fits: [],
});

export const BAR = 1;
export const DB_HANDLE = 2;

export const items: Item[] = [
  handle(BAR, "Barbell", 17),
  handle(DB_HANDLE, "Adjustable dumbbell", 3, 2),
  plate(10, 44, 2),
  plate(11, 22, 2),
  plate(12, 11, 2),
  plate(13, 5.5, 4),
  plate(14, 2.75, 2),
  // The dumbbells' own plates: they don't go on the barbell.
  plate(15, 5, 4, [DB_HANDLE]),
  plate(16, 2.5, 4, [DB_HANDLE]),
  ...[2, 3, 5, 8, 10, 12, 30].map((w, i) => dumbbell(20 + i, w)),
];
