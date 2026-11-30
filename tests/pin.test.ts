import { describe, expect, it } from 'vitest';
import { newRecoveryCode, pinKeys, ready, unwrapRecovery, wrapRecovery } from '@talkie/e2ee';

describe('backup PIN', () => {
  it('derives the same auth key as the Android app', async () => {
    await ready();
    // The Android app (sodium_libs crypto_generichash) must give the same value.
    expect(pinKeys('123456', 'AAAAAAAAAAAAAAAAAAAAAA').authKey).toBe(PIN_VECTOR);
  });

  it('wraps and unwraps the recovery key only with the right PIN and server key', async () => {
    await ready();
    const code = newRecoveryCode();
    const server = 'AgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgI';
    const right = pinKeys('246810', 'AQEBAQEBAQEBAQEBAQEBAQ');
    const wrapped = wrapRecovery(code, right.wrapSeed, server);
    expect(unwrapRecovery(wrapped, right.wrapSeed, server)).toBe(code);
    expect(() => unwrapRecovery(wrapped, pinKeys('246811', 'AQEBAQEBAQEBAQEBAQEBAQ').wrapSeed, server)).toThrow();
    expect(() => unwrapRecovery(wrapped, right.wrapSeed, 'AwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwM')).toThrow();
  });
});

const PIN_VECTOR = 'ZgK49BTB2oIp27vA9pxodVdUktlC1nx7sHi1w7urFy8';
