/**
 * Kasa sayımı / düzeltme formunun doğrulaması. Saf: para ayrıştırıcısı
 * dışarıdan gelir (tests/sayimForm.check.mjs bu dosyayı doğrudan içe aktarır).
 */
type Ayrac = (metin: string) => number | null

export function sayimGirdisi(metin: string, parse: Ayrac): { kurus: number } | { hata: string } {
  if (metin.trim() === '') return { hata: 'Sayılan nakdi girin.' }
  const kurus = parse(metin)
  if (kurus === null) return { hata: 'Geçerli bir tutar girin.' }
  return { kurus }
}

export function duzeltmeGirdisi(
  metin: string,
  sebep: string,
  onceki: number,
  parse: Ayrac,
): { kurus: number; sebep: string } | { hata: string } {
  if (metin.trim() === '') return { hata: 'Doğru tutarı girin.' }
  const kurus = parse(metin)
  if (kurus === null) return { hata: 'Geçerli bir tutar girin.' }
  const s = sebep.trim()
  if (s === '') return { hata: 'Sebebi yazın.' }
  if (kurus === onceki) return { hata: 'Tutar kaydedilenle aynı.' }
  return { kurus, sebep: s }
}
