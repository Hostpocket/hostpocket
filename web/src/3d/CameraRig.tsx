import { useRef } from 'react'
import { useFrame } from '@react-three/fiber'
import { Vector3 } from 'three'
import { scrollState, damp } from '../lib/state'
import { CAMERA_POS, CAMERA_LOOK, evalKeyframes } from './layout'

const targetPos = new Vector3()
const targetLook = new Vector3()

interface CameraRigProps {
  reducedMotion?: boolean
}

/**
 * Beat-driven dolly/orbit plus a light pointer parallax.
 * Reads scrollState every frame; never triggers React renders.
 */
export function CameraRig({ reducedMotion = false }: CameraRigProps) {
  const look = useRef(new Vector3(0, 0.45, 0))

  useFrame(({ camera }, delta) => {
    const beat = reducedMotion ? 0 : scrollState.beat

    evalKeyframes(CAMERA_POS, beat, targetPos)
    evalKeyframes(CAMERA_LOOK, beat, targetLook)

    if (!reducedMotion) {
      // Pointer parallax: subtle counter-drift
      targetPos.x += scrollState.pointerX * 0.22
      targetPos.y += -scrollState.pointerY * 0.14
      targetLook.x += scrollState.pointerX * 0.05
    }

    camera.position.x = damp(camera.position.x, targetPos.x, 3.2, delta)
    camera.position.y = damp(camera.position.y, targetPos.y, 3.2, delta)
    camera.position.z = damp(camera.position.z, targetPos.z, 3.2, delta)

    look.current.x = damp(look.current.x, targetLook.x, 3.2, delta)
    look.current.y = damp(look.current.y, targetLook.y, 3.2, delta)
    look.current.z = damp(look.current.z, targetLook.z, 3.2, delta)
    camera.lookAt(look.current)
  })

  return null
}
