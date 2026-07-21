# cl-sap-servicelayer-ruby

Cliente Ruby para SAP Business One Service Layer. Port fiel de
[cl-sap-servicelayer-dotnet](https://bitbucket.org/clavisco/cl-sap-servicelayer-dotnet) (**CL.SL**).

## ¿Por qué existe?

SAP Service Layer es la API principal para interactuar con SAP Business One. Todos los
productos Clavisco necesitan consumirla: leer socios de negocios, crear documentos,
consultar inventario, etc.

Sin este submódulo, cada producto implementaría su propio cliente HTTP para SAP, con
diferente manejo de sesiones, diferentes patrones de retry, y diferente manejo de errores.
Esto ya fue un problema en .NET antes de crear `CL.SL` — por eso existe.

## ¿Qué ofrece?

| Componente | Descripción | Equivalente .NET |
|------------|-------------|------------------|
| `Client` | `get`/`post`/`patch`/`delete` genéricos con auto-login y retry | `SlExtensions` |
| `LoadBalancer` | Singleton session pool por consumer | `LoadBalancer` |
| `Node` | Sesión individual con HTTP persistente y Mutex | `Node` |
| `OdataFilter` | Builder tipado para filtros OData con escaping | Query builder |
| `ObjectBuilder` | Payload builder: field removal, UDF flatten | `BuildServiceLayerObject` |
| `BatchBuilder` | Operaciones batch multipart ($batch) | `ServiceLayerBatchWriter` |
| `AttachmentUploader` | Upload de archivos a Attachments2 | `AttachmentOperationsBuilder` |

`Client` es un driver puro: no sabe qué es una UDT, un UDF, ni ninguna
convención de nombres de SAP (el prefijo `@` de las UDTs, el `U_` de los
campos, etc.). Quien llame a `get`/`post`/`patch`/`delete` es responsable de
armar el resource/body exactos que espera SAP. La lógica de UDTs/UDFs
(schemas declarativos, diff/sync, creación) vive en el submódulo
`cl-sap-udfs-ruby`, que consume este `Client` sin ningún helper intermedio.

## Arquitectura

Replica fielmente la arquitectura de .NET:

- **Session pooling**: Keyed por `{owner}|{db}|{user}`, thread-safe
- **Per-session Mutex**: Un request a la vez por consumer (evita conflictos en SAP)
- **HTTP reuse**: Conexión persistente por sesión (no crea conexión por request)
- **Auto-reconnect**: Detecta sesión expirada (20 min) y re-autentica
- **ROUTEID**: Captura cookie de load balancer SAP para afinidad de sesión
- **Retry**: Configurable con fresh session en cada intento

## Uso como submódulo

```bash
git submodule add git@bitbucket.org:clavisco/cl-sap-servicelayer-ruby.git vendor/clavisco/service_layer
```

```ruby
require_relative "vendor/clavisco/service_layer/lib/clavisco/service_layer"

client = Clavisco::ServiceLayer::Client.new(
  base_url: "https://server:50000/b1s/v1/",
  company_db: "MY_DB",
  username: "manager",
  password: "secret",
  session_owner_id: "user@company.com"  # Unique per consumer
)

# CRUD — vos armás el resource y el body exactos que espera SAP
partners = client.get("BusinessPartners", params: { "$top" => 10 })
client.post("Orders", body: { CardCode: "C001", DocumentLines: [...] })
client.patch("Orders(123)", body: { Comments: "Updated" })
client.delete("Orders(123)")

# UDTs/UDFs — no hay helpers acá. Vos armás el recurso y el body:
client.post("UserTablesMD", body: { TableName: "CL_EMA_LOG_EVENTS", TableDescription: "Log Events" })
client.post("U_CL_EMA_LOG_EVENTS", body: { Code: "1", Name: "1", U_Event: "login" })
rows = client.get("U_CL_EMA_LOG_EVENTS", params: { "$filter" => "U_Event eq 'login'" })
# Para el flujo declarativo (JSON schemas, diff/sync) usá cl-sap-udfs-ruby en vez de
# armar esto a mano.

# Batch
batch = client.batch
batch.add(:post, "Orders", body: order1)
batch.add(:post, "Orders", body: order2)
batch.execute

# Attachments
client.attachments.upload([{ file_name: "doc.pdf", content: File.read("doc.pdf") }])
```

## Estructura

```
lib/clavisco/service_layer/
  client.rb              # Client + LoadBalancer singleton
  node.rb                # Session container con HTTP persistente
  odata_filter.rb        # OData query builder
  object_builder.rb      # Payload builder (field removal, UDF flatten)
  batch_builder.rb       # $batch multipart operations
  attachment_uploader.rb # Attachments2 file upload
```
