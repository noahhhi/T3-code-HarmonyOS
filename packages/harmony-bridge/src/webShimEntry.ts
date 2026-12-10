import { installHarmonyWebShim } from "./webShim.js";

if (typeof window !== "undefined") {
  installHarmonyWebShim(window);
}
