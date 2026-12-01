/**
 * Which picture goes where, when a camera event has a car close-up (101,
 * bridge 1.4.8 F6, owner 01.12).
 *
 * The bridge stores two photos per event: the scene (`kamera/<id>.jpg`, the
 * whole lane shrunk to 1280 px) and the car close-up (`kamera/<id>-yakin.jpg`,
 * the car's box + 10 % from the full-resolution frame). The small photo shows
 * the close-up, so the car and its plate are readable at a glance; tapping it
 * opens the scene full screen, so staff see where the car was.
 *
 * Older events, phone photos and events whose close-up failed have only the
 * scene: they look exactly as before.
 *
 * Pure, no imports — checked by `node tests/fotoYakin.check.mjs`. The terminal
 * (`terminal/src/parcalar.tsx`, `Foto`) follows the same rule.
 */

/** The small photo: the close-up if there is one, else the scene. */
export function kucukFoto(
  sahne: string | null | undefined,
  yakin: string | null | undefined,
): string | null {
  return yakin || sahne || null
}

/** The full-screen photo: the scene if there is one, else the close-up. */
export function buyukFoto(
  sahne: string | null | undefined,
  yakin: string | null | undefined,
): string | null {
  return sahne || yakin || null
}
