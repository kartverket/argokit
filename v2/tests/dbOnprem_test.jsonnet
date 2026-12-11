local argokit = import '../jsonnet/argokit.libsonnet';
local test = import 'github.com/jsonnet-libs/testonnet/main.libsonnet';
local dbOnprem = argokit.db.dbOnprem;
local dbOnpremRestore = argokit.db.dbOnpremRestore;

local findObject(objects, kind) = std.filter(function(obj) obj.kind == kind, objects)[0];

local usersConfig = {
  gcpProject: 'test-gcp-project',
  users: {
    testUser: {
      isWriteUser: false,
    },
  },
};

local dbOnpremConfig(config) = dbOnprem.new(usersConfig + config);
local clusterSpec(config) = findObject(dbOnpremConfig(config).items, 'Cluster').spec;
local databaseSpec(config) = findObject(dbOnpremConfig(config).items, 'Database').spec;
local restoreClusterSpec(config) = findObject(
  dbOnpremRestore.restore({
    databaseName: 'restore-sizing',
    environment: 'sandbox',
    backupSourceClusterName: 'source',
    storageSizeGi: 2,
  } + config).items,
  'Cluster'
).spec;
local restoreItems(config) = dbOnpremRestore.restore({
  databaseName: 'restore-sizing',
  environment: 'sandbox',
  backupSourceClusterName: 'source',
  storageSizeGi: 2,
} + config).items;
local restoreParameters(config) = restoreClusterSpec(config).postgresql.parameters;
local networkPolicyNames(config) = std.sort([
  obj.metadata.name
  for obj in dbOnpremConfig(config).items
  if obj.kind == 'NetworkPolicy'
]);

test.new(std.thisFile)
+ test.case.new(
  name='dbOnprem keeps database-only extensions out of cluster image extensions',
  test=test.expect.eqDiff(
    actual=local config = {
      databaseName: 'database-only',
      extensions: ['plpgsql'],
      imageExtensions: [],
    }; {
      clusterExtensions: if std.objectHas(clusterSpec(config).postgresql, 'extensions') then clusterSpec(config).postgresql.extensions else null,
      databaseExtensions: databaseSpec(config).extensions,
    },
    expected={
      clusterExtensions: null,
      databaseExtensions: [{ ensure: 'present', name: 'plpgsql' }],
    },
  ),
)
+ test.case.new(
  name='dbOnprem activates catalog-backed image extensions in the database',
  test=test.expect.eqDiff(
    actual=local config = {
      databaseName: 'catalog-backed',
      extensions: [{ name: 'plpgsql', ensure: 'absent', version: '1.0' }],
      imageExtensions: [
        'postgis',
        { name: 'pgmq', ensure: 'absent', version: '1.5.0' },
      ],
    }; {
      imageCatalogRef: clusterSpec(config).imageCatalogRef,
      clusterExtensions: clusterSpec(config).postgresql.extensions,
      databaseExtensions: databaseSpec(config).extensions,
    },
    expected={
      imageCatalogRef: {
        apiGroup: 'postgresql.cnpg.io',
        kind: 'ClusterImageCatalog',
        name: 'cnpg-psql-std',
        major: 18,
      },
      clusterExtensions: [
        { name: 'postgis' },
        { name: 'pgmq', version: '1.5.0' },
      ],
      databaseExtensions: [
        { ensure: 'absent', name: 'plpgsql', version: '1.0' },
        { ensure: 'present', name: 'postgis' },
        { ensure: 'absent', name: 'pgmq', version: '1.5.0' },
      ],
    },
  ),
)
+ test.case.new(
  name='dbOnprem preserves direct image configuration only on the cluster',
  test=test.expect.eqDiff(
    actual=local config = {
      databaseName: 'direct-image',
      extensions: [],
      imageExtensions: [
        {
          name: 'postgis',
          ensure: 'present',
          version: '3.6.2',
          env: [
            { name: 'GDAL_DATA', value: '${image_root}/share/gdal' },
            { name: 'PROJ_DATA', value: '${image_root}/share/proj' },
          ],
          image: {
            reference: 'ghcr.io/kartverket/nrl-postgis-extension-test:3.6.2-18-trixie',
          },
          ld_library_path: ['system'],
          extension_control_path: ['share/extension'],
          dynamic_library_path: ['lib'],
          bin_path: ['bin'],
        },
      ],
    }; {
      imageCatalogRef: clusterSpec(config).imageCatalogRef,
      clusterExtensions: clusterSpec(config).postgresql.extensions,
      databaseExtensions: databaseSpec(config).extensions,
    },
    expected={
      imageCatalogRef: {
        apiGroup: 'postgresql.cnpg.io',
        kind: 'ClusterImageCatalog',
        name: 'cnpg-psql-std',
        major: 18,
      },
      clusterExtensions: [
        {
          name: 'postgis',
          version: '3.6.2',
          env: [
            { name: 'GDAL_DATA', value: '${image_root}/share/gdal' },
            { name: 'PROJ_DATA', value: '${image_root}/share/proj' },
          ],
          image: {
            reference: 'ghcr.io/kartverket/nrl-postgis-extension-test:3.6.2-18-trixie',
          },
          ld_library_path: ['system'],
          extension_control_path: ['share/extension'],
          dynamic_library_path: ['lib'],
          bin_path: ['bin'],
        },
      ],
      databaseExtensions: [
        { ensure: 'present', name: 'postgis', version: '3.6.2' },
      ],
    },
  ),
)
+ test.case.new(
  name='dbOnprem supports explicit imageCatalogRef override',
  test=test.expect.eqDiff(
    actual=clusterSpec({
      databaseName: 'catalog-override',
      imageCatalogRef: {
        apiGroup: 'postgresql.cnpg.io',
        kind: 'ImageCatalog',
        name: 'team-postgresql',
        major: 18,
      },
      imageExtensions: ['postgis'],
    }).imageCatalogRef,
    expected={
      apiGroup: 'postgresql.cnpg.io',
      kind: 'ImageCatalog',
      name: 'team-postgresql',
      major: 18,
    },
  ),
)
+ test.case.new(
  name='dbOnprem selects a PostgreSQL major from its default catalog',
  test=test.expect.eqDiff(
    actual=clusterSpec({ databaseName: 'major-shortcut', postgresMajor: 19 }).imageCatalogRef,
    expected={
      apiGroup: 'postgresql.cnpg.io',
      kind: 'ClusterImageCatalog',
      name: 'cnpg-psql-std',
      major: 19,
    },
  ),
)
+ test.case.new(
  name='dbOnprem explicit imageCatalogRef takes precedence over postgresMajor',
  test=test.expect.eqDiff(
    actual=clusterSpec({
      databaseName: 'major-override',
      postgresMajor: 19,
      imageCatalogRef: {
        apiGroup: 'postgresql.cnpg.io',
        kind: 'ImageCatalog',
        name: 'team-postgresql',
        major: 18,
      },
    }).imageCatalogRef,
    expected={
      apiGroup: 'postgresql.cnpg.io',
      kind: 'ImageCatalog',
      name: 'team-postgresql',
      major: 18,
    },
  ),
)
+ test.case.new(
  name='dbOnprem selects version-specific I/O worker parameters',
  test=test.expect.eqDiff(
    actual={
      major18: {
        io_workers: clusterSpec({ databaseName: 'io-workers-18' }).postgresql.parameters.io_workers,
        hasMin: std.objectHas(
          clusterSpec({ databaseName: 'io-workers-18' }).postgresql.parameters,
          'io_min_workers'
        ),
      },
      major19: {
        io_min_workers: clusterSpec({
          databaseName: 'io-workers-19',
          postgresMajor: 19,
        }).postgresql.parameters.io_min_workers,
        io_max_workers: clusterSpec({
          databaseName: 'io-workers-19',
          postgresMajor: 19,
        }).postgresql.parameters.io_max_workers,
        hasIoWorkers: std.objectHas(
          clusterSpec({
            databaseName: 'io-workers-19',
            postgresMajor: 19,
          }).postgresql.parameters,
          'io_workers'
        ),
      },
      customMajor19: local params = clusterSpec({
          databaseName: 'io-workers-custom-catalog',
          imageCatalogRef: {
            apiGroup: 'postgresql.cnpg.io',
            kind: 'ClusterImageCatalog',
            name: 'cnpg-psql-std',
            major: 19,
          },
          postgresqlParameters: {
            io_min_workers: '4',
            io_max_workers: '24',
          },
        }).postgresql.parameters;
        {
          io_min_workers: params.io_min_workers,
          io_max_workers: params.io_max_workers,
        },
    },
    expected={
      major18: {
        io_workers: '16',
        hasMin: false,
      },
      major19: {
        io_min_workers: '2',
        io_max_workers: '16',
        hasIoWorkers: false,
      },
      customMajor19: {
        io_min_workers: '4',
        io_max_workers: '24',
      },
    },
  ),
)
+ test.case.new(
  name='dbOnprem omits database extensions when none are configured',
  test=test.expect.eqDiff(
    actual=std.objectHas(databaseSpec({ databaseName: 'no-extensions' }), 'extensions'),
    expected=false,
  ),
)
+ test.case.new(
  name='dbOnprem includes its network policies',
  test=test.expect.eqDiff(
    actual=networkPolicyNames({ databaseName: 'network-policies' }),
    expected=[
      'accept-ambient-traffic',
      'allow-dbs-connectivity-to-peers',
      'allow-dbs-to-receive-barman-connections',
      'allow-dbs-to-receive-cnpg-operator-checks',
      'allow-egress-to-kube-api',
      'allow-istio-pg-gateway',
      'allow-metrics-scraping-to-dbs',
    ],
  ),
)
+ test.case.new(
  name='dbOnpremRestore applies its default image catalog and supports an override',
  test=test.expect.eqDiff(
    actual={
      defaultRef: restoreClusterSpec({}).imageCatalogRef,
      customRef: restoreClusterSpec({
        imageCatalogRef: {
          apiGroup: 'postgresql.cnpg.io',
          kind: 'ImageCatalog',
          name: 'team-postgresql',
          major: 18,
        },
      }).imageCatalogRef,
      selectedMajor: restoreClusterSpec({ postgresMajor: 18 }).imageCatalogRef,
    },
    expected={
      defaultRef: {
        apiGroup: 'postgresql.cnpg.io',
        kind: 'ClusterImageCatalog',
        name: 'cnpg-psql-std',
        major: 18,
      },
      customRef: {
        apiGroup: 'postgresql.cnpg.io',
        kind: 'ImageCatalog',
        name: 'team-postgresql',
        major: 18,
      },
      selectedMajor: {
        apiGroup: 'postgresql.cnpg.io',
        kind: 'ClusterImageCatalog',
        name: 'cnpg-psql-std',
        major: 18,
      },
    },
  ),
)
+ test.case.new(
  name='dbOnpremRestore writes archived WALs to a separate S3 destination',
  test=test.expect.eqDiff(
    actual=local items = restoreItems({
      databaseName: 'skreri-fkbtest',
      backupSourceClusterName: 'skreri-fkbtest',
    });
    {
      targetDestination: std.filter(
        function(store) store.metadata.name == 's3-store',
        items
      )[0].spec.configuration.destinationPath,
      sourceDestination: std.filter(
        function(store) store.metadata.name == 's3-store-restore-source',
        items
      )[0].spec.configuration.destinationPath,
    },
    expected={
      targetDestination: 's3://dbabucket/skreri-fkbtest-restore',
      sourceDestination: 's3://dbabucket/skreri-fkbtest',
    },
  ),
)
+ test.case.new(
  name='dbOnpremRestore uses a distinct restore hostname while routing to the restore cluster',
  test=test.expect.eqDiff(
    actual=local items = restoreItems({ databaseName: 'skreri-fkbtest' });
    {
      certificateDnsNames: findObject(items, 'Certificate').spec.dnsNames,
      writeRouteHostnames: std.filter(
        function(route) route.metadata.name == 'skreri-fkbtest-cluster-write',
        items
      )[0].spec.hostnames,
      writeRouteBackend: std.filter(
        function(route) route.metadata.name == 'skreri-fkbtest-cluster-write',
        items
      )[0].spec.rules[0].backendRefs[0].name,
    },
    expected={
      certificateDnsNames: [
        'skreri-fkbtest-restore-write.db-sandbox.kartverket-intern.cloud',
        'skreri-fkbtest-restore-read.db-sandbox.kartverket-intern.cloud',
      ],
      writeRouteHostnames: [
        'skreri-fkbtest-restore-write.db-sandbox.kartverket-intern.cloud',
      ],
      writeRouteBackend: 'skreri-fkbtest-cluster-rw',
    },
  ),
)
+ test.case.new(
  name='dbOnprem and dbOnpremRestore use shared resource-size profiles',
  test=test.expect.eqDiff(
    actual=local onpremResources = clusterSpec({
      databaseName: 'shared-sizing',
      resourceSize: 'S',
    }).resources;
    local restoreResources = restoreClusterSpec({
      resourceSize: 'S',
    }).resources;
    {
      onprem: onpremResources,
      restore: restoreResources,
    },
    expected={
      onprem: {
        requests: { memory: '5Gi', cpu: '500m' },
        limits: { memory: '5Gi', cpu: '500m' },
      },
      restore: {
        requests: { memory: '5Gi', cpu: '500m' },
        limits: { memory: '5Gi', cpu: '500m' },
      },
    },
  ),
)
+ test.case.new(
  name='dbOnpremRestore applies resource-profile tuning and accepts overrides',
  test=test.expect.eqDiff(
    actual=local params = restoreParameters({ resourceSize: 'M' });
    {
      shared_buffers: params.shared_buffers,
      effective_cache_size: params.effective_cache_size,
      maintenance_work_mem: params.maintenance_work_mem,
      autovacuum_work_mem: params.autovacuum_work_mem,
      overriddenSharedBuffers: restoreParameters({
        resourceSize: 'M',
        postgresqlParameters: {
          shared_buffers: '1024MB',
        },
      }).shared_buffers,
    },
    expected={
      shared_buffers: '2176MB',
      effective_cache_size: '6144MB',
      maintenance_work_mem: '512MB',
      autovacuum_work_mem: '128MB',
      overriddenSharedBuffers: '1024MB',
    },
  ),
)
