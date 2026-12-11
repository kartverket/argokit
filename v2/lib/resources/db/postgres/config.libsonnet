local commonDefaults = {
  instances: 2,
  enablePDB: false,
  dbaAccess: false,
  resourceSize: 'S',
  storageSizeGi: 5,

  postgresMajor: null,
  imageCatalogRef: null,
  defaultImageCatalogRef: {
    apiGroup: 'postgresql.cnpg.io',
    kind: 'ClusterImageCatalog',
    name: 'cnpg-psql-std',
    major: 18,
  },

  extensions: [],
  imageExtensions: [],

  postgresqlParameters: {
    max_connections: '100',
    log_statement: 'ddl',
    log_line_prefix: '%t [%p] %h ',
    'auto_explain.log_min_duration': '20s',
    wal_keep_size: '2048MB',
    min_wal_size: '1GB',
    max_wal_size: '4GB',
    wal_compression: 'lz4',
    io_method: 'worker',
    effective_io_concurrency: '32',
    jit: 'off',
    work_mem: '6MB',
    huge_pages: 'try',
  },
};

local resolve(config, workloadDefaults) =
  local baseDefaults = commonDefaults + workloadDefaults;
  local effectiveConfig = baseDefaults + config;
  local effectiveImageCatalogRef =
    if effectiveConfig.imageCatalogRef != null then effectiveConfig.imageCatalogRef
    else if effectiveConfig.postgresMajor != null then
      effectiveConfig.defaultImageCatalogRef + { major: effectiveConfig.postgresMajor }
    else effectiveConfig.defaultImageCatalogRef;
  local major = effectiveImageCatalogRef.major;
  local workerParameters = ['io_workers', 'io_min_workers', 'io_max_workers'];
  local baseParameters =
    commonDefaults.postgresqlParameters
    + (if std.objectHas(workloadDefaults, 'postgresqlParameters')
       then workloadDefaults.postgresqlParameters else {});
  local compatibleBaseParameters = {
    [name]: baseParameters[name]
    for name in std.objectFields(baseParameters)
    if !std.member(workerParameters, name)
  };
  local versionParameters =
    if major > 18 then {
      io_min_workers: '2',
      io_max_workers: '16',
    } else {
      io_workers: '16',
    };
  local defaults = baseDefaults + {
    postgresqlParameters: compatibleBaseParameters + versionParameters,
  };
  local userParameters =
    if std.objectHas(config, 'postgresqlParameters')
    then config.postgresqlParameters else {};
  local environment =
    if std.objectHas(config, 'environment')
    then config.environment
    else defaults.environment;

  assert major <= 18 || !std.objectHas(userParameters, 'io_workers') :
    'io_workers is not supported with PostgreSQL 19+; use io_min_workers and io_max_workers';

  defaults + config + {
    dbaAccess:
      if std.objectHas(config, 'dbaAccess')
      then config.dbaAccess
      else environment == 'sandbox',
    postgresqlParameters: defaults.postgresqlParameters
      + (if std.objectHas(config, 'postgresqlParameters')
         then config.postgresqlParameters else {}),
  };

{
  commonDefaults: commonDefaults,
  resolve: resolve,
}
