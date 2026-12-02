export interface NativeEffectConfig {
  nodeType: number;
  variant: number;
  gains: number[];
  vocalMix: number;
  pitch: number;
  tempo: number;
  x: number;
  y: number;
  z: number;
  radius: number;
  angle: number;
  rotationTime: number;
  gender: number;
  direction: number;
  voicePitch: number;
  mixUri: string;
}
export interface NativeEffects {
  supportedNodes(): number[];
  process(id: number, uri: string, fd: number, length: number, output: string,
    config: NativeEffectConfig): Promise<string>;
  cancel(id: number): void;
}
declare const effects: NativeEffects;
export default effects;
