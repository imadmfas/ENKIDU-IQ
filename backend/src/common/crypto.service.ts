import { Injectable } from '@nestjs/common';
import { createCipheriv, createDecipheriv, createHash, createHmac, hkdfSync, randomBytes, randomInt, scryptSync, timingSafeEqual } from 'crypto';
import { loadConfig } from './config';

// Unambiguous alphabet: no 0/O, 1/I/L — readable over the phone and on paper.
const ID_ALPHABET = '23456789ABCDEFGHJKMNPQRSTUVWXYZ';

@Injectable()
export class CryptoService {
  private readonly encKey: Buffer;
  private readonly macKey: Buffer;

  constructor() {
    const root = loadConfig().dataKey;
    this.encKey = Buffer.from(hkdfSync('sha256', root, Buffer.alloc(0), 'enkidu/enc/v1', 32));
    this.macKey = Buffer.from(hkdfSync('sha256', root, Buffer.alloc(0), 'enkidu/mac/v1', 32));
  }

  /** AES-256-GCM. Output: v1.<iv>.<tag>.<ciphertext> (base64url). */
  encrypt(plain: string): string {
    const iv = randomBytes(12);
    const c = createCipheriv('aes-256-gcm', this.encKey, iv);
    const ct = Buffer.concat([c.update(plain, 'utf8'), c.final()]);
    return ['v1', iv.toString('base64url'), c.getAuthTag().toString('base64url'), ct.toString('base64url')].join('.');
  }

  decrypt(blob: string): string {
    const [v, iv, tag, ct] = blob.split('.');
    if (v !== 'v1') throw new Error('Unknown ciphertext version');
    const d = createDecipheriv('aes-256-gcm', this.encKey, Buffer.from(iv, 'base64url'));
    d.setAuthTag(Buffer.from(tag, 'base64url'));
    return Buffer.concat([d.update(Buffer.from(ct, 'base64url')), d.final()]).toString('utf8');
  }

  /** Keyed hash for secrets we must look up but never store (OTP codes, tokens). */
  mac(value: string): string {
    return createHmac('sha256', this.macKey).update(value).digest('hex');
  }

  macEquals(value: string, expectedHex: string): boolean {
    const a = Buffer.from(this.mac(value), 'hex');
    const b = Buffer.from(expectedHex, 'hex');
    return a.length === b.length && timingSafeEqual(a, b);
  }

  /** Clinic PINs: salted scrypt, peppered with the MAC key so a leaked table alone cannot be brute-forced offline. */
  hashPin(pin: string): string {
    const salt = randomBytes(16);
    const h = scryptSync(this.mac(pin), salt, 32, { N: 16384, r: 8, p: 1 });
    return ['s1', salt.toString('base64url'), h.toString('base64url')].join('$');
  }

  verifyPin(pin: string, stored: string): boolean {
    const [v, salt, hash] = stored.split('$');
    if (v !== 's1') return false;
    const h = scryptSync(this.mac(pin), Buffer.from(salt, 'base64url'), 32, { N: 16384, r: 8, p: 1 });
    const expected = Buffer.from(hash, 'base64url');
    return h.length === expected.length && timingSafeEqual(h, expected);
  }

  sha256(value: string | Buffer): string {
    return createHash('sha256').update(value).digest('hex');
  }

  token(bytes = 32): string {
    return randomBytes(bytes).toString('base64url');
  }

  otp(): string {
    return randomInt(0, 1_000_000).toString().padStart(6, '0');
  }

  randomCode(length: number): string {
    let out = '';
    for (let i = 0; i < length; i++) out += ID_ALPHABET[randomInt(0, ID_ALPHABET.length)];
    return out;
  }

  /** ENK-IQ-XXXX-XXXX — 31^8 ≈ 8.5e11 combinations; uniqueness enforced by the DB. */
  enkiduPatientId(): string {
    return `ENK-IQ-${this.randomCode(4)}-${this.randomCode(4)}`;
  }
}
