// do-work/vrm-stage.mjs
// Browser side of kind "vrm": loads the VRM at /model.vrm and draws one frame per renderFrame(i) with three.js.
import * as THREE from 'three';
import { GLTFLoader } from 'three/addons/loaders/GLTFLoader.js';
import { VRMLoaderPlugin, VRMUtils } from '@pixiv/three-vrm';

export async function setupVrm(track) {
  const { width, height, background } = track.stage;

  const renderer = new THREE.WebGLRenderer({ antialias: true, preserveDrawingBuffer: true });
  renderer.setPixelRatio(1);
  renderer.setSize(width, height, false);
  renderer.setClearColor(background, 1);
  document.body.appendChild(renderer.domElement);

  const scene = new THREE.Scene();
  const camera = new THREE.PerspectiveCamera(track.framing.fov, width / height, 0.05, 20);
  camera.position.set(0, track.framing.camera_y, track.framing.camera_z);
  camera.lookAt(0, track.framing.look_y, 0);
  scene.add(new THREE.AmbientLight(0xffffff, 1.4));
  const key = new THREE.DirectionalLight(0xffffff, 1.6);
  key.position.set(0.5, 1, 1.5);
  scene.add(key);

  const loader = new GLTFLoader();
  loader.register(parser => new VRMLoaderPlugin(parser));
  const gltf = await loader.loadAsync('/model.vrm');
  const vrm = gltf.userData.vrm;
  if (vrm.meta?.metaVersion === '0') VRMUtils.rotateVRM0(vrm);
  vrm.scene.position.set(track.place.x, track.place.y, 0);
  vrm.scene.scale.setScalar(track.place.scale);
  scene.add(vrm.scene);
  const missing = track.expressionNames.filter(n => !vrm.expressionManager.getExpression(n));
  if (missing.length) throw new Error(`the model has no expression ${missing.join(', ')}; the track needs them`);

  return {
    frameCount: track.frameCount,
    renderFrame(i) {
      const frame = track.frames[i];
      const t0 = performance.now();
      for (const name of track.expressionNames) vrm.expressionManager.setValue(name, frame.w[name] ?? 0);
      vrm.update(1 / track.fps);
      renderer.render(scene, camera);
      renderer.getContext().finish();
      return performance.now() - t0;
    },
    capture() {
      return renderer.domElement.toDataURL('image/png');
    },
  };
}
