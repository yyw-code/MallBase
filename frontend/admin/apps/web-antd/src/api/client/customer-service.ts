import { requestClient } from '#/api/request';

export namespace CustomerServiceCatalogApi {
  export interface CatalogItem {
    code: string;
    enabled: boolean;
    name: string;
    [key: string]: unknown;
  }

  export interface Catalog {
    catalogVersion: string;
    connectorTools: CatalogItem[];
    platform: {
      authentication: string;
      baseUrl: string;
      code: string;
      h5Origins: string[];
      healthCheckPath: string;
      name: string;
    };
    resourceModels: CatalogItem[];
    schema: string;
    schemaVersion: number;
    workbenchModules: CatalogItem[];
  }
}

/** 读取由 MallBase 后端生成的无密钥 Customer Service 完整清单。 */
export async function getCustomerServiceCatalogApi() {
  return requestClient.get<CustomerServiceCatalogApi.Catalog>(
    '/client/config/customer-service/catalog',
  );
}
