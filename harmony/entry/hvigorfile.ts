import { HvigorNode, HvigorPlugin } from '@ohos/hvigor';
import { hapTasks, OhosAppContext, OhosHapContext, OhosPluginId } from '@ohos/hvigor-ohos-plugin';

function openHarmonyDeviceTypesPlugin(): HvigorPlugin {
  return {
    pluginId: 't3code-openharmony-device-types',
    apply(node: HvigorNode): void {
      node.afterNodeEvaluate((evaluatedNode: HvigorNode) => {
        const parentNode = evaluatedNode.getParentNode();
        const appContext = parentNode?.getContext(OhosPluginId.OHOS_APP_PLUGIN) as OhosAppContext | undefined;
        const hapContext = evaluatedNode.getContext(OhosPluginId.OHOS_HAP_PLUGIN) as OhosHapContext | undefined;
        if (!appContext || !hapContext) {
          return;
        }
        const productName = appContext.getCurrentProduct().getProductName();
        if (productName === 'openharmony') {
          const moduleJson = hapContext.getModuleJsonOpt();
          moduleJson.module.deviceTypes = ['default', 'tablet', '2in1'];
          hapContext.setModuleJsonOpt(moduleJson);
        }
      });
    }
  };
}

export default {
  system: hapTasks,
  plugins: [openHarmonyDeviceTypesPlugin()]
};
