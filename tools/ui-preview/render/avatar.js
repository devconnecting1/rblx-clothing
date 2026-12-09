// Renders the ViewportFrame contents captured by the mock (the cloned
// character inside the WorldModel) with three.js. Parts are drawn as blocks
// with the exact sizes/CFrames/colors the UI code saw, through the camera the
// real AvatarPreview code positioned. Real Roblox meshes, textures and
// clothing cannot be fetched, so this is a blocky approximation.

import * as THREE from "three";

const color = (c) => new THREE.Color().setRGB(c[0], c[1], c[2], THREE.SRGBColorSpace);

// Roblox CFrame components: x, y, z, R00..R22 (columns = right, up, back).
function cframeMatrix(cf) {
  const [x, y, z, r00, r01, r02, r10, r11, r12, r20, r21, r22] = cf;
  return new THREE.Matrix4().set(r00, r01, r02, x, r10, r11, r12, y, r20, r21, r22, z, 0, 0, 0, 1);
}

function addFace(head, size) {
  // Simple face decal on the head's front (-Z is "forward" in Roblox).
  const mat = new THREE.MeshBasicMaterial({ color: 0x1f2937 });
  const z = -size[2] / 2 - 0.005;
  for (const ex of [-0.22, 0.22]) {
    const eye = new THREE.Mesh(new THREE.PlaneGeometry(0.12, 0.2), mat);
    eye.position.set(ex, 0.12, z);
    eye.rotation.y = Math.PI;
    head.add(eye);
  }
  const smile = new THREE.Mesh(new THREE.PlaneGeometry(0.42, 0.07), mat);
  smile.position.set(0, -0.2, z);
  smile.rotation.y = Math.PI;
  head.add(smile);
}

export async function renderViewport(canvas, width, height, data) {
  canvas.width = Math.max(1, width);
  canvas.height = Math.max(1, height);
  const renderer = new THREE.WebGLRenderer({
    canvas,
    alpha: true,
    antialias: true,
    preserveDrawingBuffer: true,
  });
  renderer.setSize(canvas.width, canvas.height, false);
  renderer.outputColorSpace = THREE.SRGBColorSpace;
  renderer.setClearColor(0x000000, 0);

  const scene = new THREE.Scene();
  // ViewportFrame lighting model: Ambient + one directional LightColor.
  scene.add(new THREE.AmbientLight(color(data.ambient), Math.PI * 0.75));
  const sun = new THREE.DirectionalLight(color(data.lightColor), Math.PI * 0.55);
  const d = new THREE.Vector3(...data.lightDirection).normalize();
  sun.position.copy(d.clone().multiplyScalar(-20));
  scene.add(sun);
  scene.add(sun.target);

  const edgeMat = new THREE.LineBasicMaterial({
    color: 0x000000,
    transparent: true,
    opacity: 0.25,
  });
  for (const part of data.parts) {
    const geo = new THREE.BoxGeometry(...part.size);
    const mesh = new THREE.Mesh(geo, new THREE.MeshLambertMaterial({ color: color(part.color) }));
    mesh.matrixAutoUpdate = false;
    mesh.matrix.copy(cframeMatrix(part.cframe));
    mesh.add(new THREE.LineSegments(new THREE.EdgesGeometry(geo), edgeMat));
    if (part.name === "Head") addFace(mesh, part.size);
    scene.add(mesh);
  }

  const cam = new THREE.PerspectiveCamera(data.camera.fov, canvas.width / canvas.height, 0.1, 1000);
  cam.matrixAutoUpdate = false;
  cam.matrix.copy(cframeMatrix(data.camera.cframe));
  cam.matrixWorld.copy(cam.matrix);
  cam.matrixWorldInverse.copy(cam.matrix).invert();

  renderer.render(scene, cam);
  renderer.dispose();
}
