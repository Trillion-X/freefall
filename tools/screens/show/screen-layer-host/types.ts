// tools/screens/show/screen-layer-host/types.ts
//
// Shared runtime types for the composable Screen-Layer Host.

import type {
  MarkOperationRecord,
  MarkStyleRecord,
  MarkToolRecord,
  MarkTarget,
} from '../../../addressed-marks/read-data/addressed-marks.ts';
import type { CanvasCamera } from '../../../graph-canvas/show/types.ts';

export interface LayerRecord {
  path: string;
  name: string;
  made_by: string;
  visible: boolean;
  locked?: boolean;
  opacity?: number;
}

export interface RecipeVersionTree {
  rootId: string;
  headId: string;
  heads: string[];
  versions: Record<string, RecipeVersionNode>;
  childrenByParent: Record<string, string[]>;
}

export interface RecipeVersionNode {
  id: string;
  parentId: string | null;
  revertedToId?: string;
  actor: string;
  createdAt: string;
  note: string;
  kind: 'root' | 'patch' | 'revert';
  ops: unknown[];
  depth: number;
  recipe: unknown;
}

export interface PlacedItemRecord {
  id: string;
  kind: string;
  layer_path: string;
  made_by: string;
  title?: string;
  x: number;
  y: number;
  width: number;
  height: number;
  z_index?: number;
  selected?: boolean;
  data: Record<string, unknown>;
  /** Optional append-only recipe version tree for interactive screen/widget items. */
  version_tree?: RecipeVersionTree;
}

export interface ScreenLayerState {
  target: MarkTarget;
  interactive: boolean;
  camera: CanvasCamera;
  layers: LayerRecord[];
  activeLayerPath: string;
  soloLayerPath: string | null;
  actor: string;
  styles: MarkStyleRecord[];
  tools: MarkToolRecord[];
  operations: MarkOperationRecord[];
  items: PlacedItemRecord[];
  selectedToolId: string;
  selectedStyleId: string;
  strokeWidth: number;
  textFontFamily: string;
  textFontSize: number;
  selectedItemId: string | null;
  selectedMarkRef: string | null;
  toolbarVisible: boolean;
  layersHudOpen: boolean;
}

export interface BridgeEvent {
  type: string;
  payload: Record<string, unknown>;
}

export type BridgeEventListener = (event: BridgeEvent) => void;

export interface XdiveLayerBridge {
  setInteractive(interactive: boolean): void;
  getInteractive(): boolean;
  setState(partial: Record<string, unknown>): void;
  getState(): ScreenLayerState;
  pushOperation(operation: Record<string, unknown>): void;
  pushStyle(style: Record<string, unknown>): void;
  pushTool(tool: Record<string, unknown>): void;
  putItem(item: Partial<PlacedItemRecord> & { kind: string }): PlacedItemRecord;
  moveItem(id: string, x: number, y: number): void;
  resizeItem(id: string, width: number, height: number): void;
  removeItem(id: string): void;
  setLayers(layers: LayerRecord[]): void;
  setActiveLayer(layerPath: string): void;
  toggleLayer(layerPath: string): void;
  patchScreenItem(itemId: string, ops: unknown[], actor?: string, note?: string): RecipeVersionNode;
  revertScreenItem(itemId: string, targetVersionId: string, actor?: string): RecipeVersionNode;
  setCamera(camera: Partial<CanvasCamera>): void;
  resetCamera(): void;
  getCamera(): CanvasCamera;
  setTheme(theme: Record<string, unknown>): void;
  onEvent(listener: BridgeEventListener): () => void;
}
