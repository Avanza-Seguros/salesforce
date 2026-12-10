# Liberación a PROD: Sitio de Empresas e Insurance Policy, sin Cobranza ni Claims

- **Rama:** `release/prod-sitio-empresas`, hecha a partir de `Siniestros-en-Claims` en el commit `ae656d1`.
- **Manifiesto:** `manifest/release-prod.xml`, con API 68.0. Tenía 632 componentes en la liberación; desde el 07/12/2026 tiene 721 (`validar-uat.xml`, 715): 680 (674) con lo que se desplegó en PROD después (ver «Cambios en PROD después de la liberación»), 25 de «Respuestas a los botones de los correos», desplegado en PROD el 04/12/2026, el flujo `Envio_Derecho_Conversion_Luxoft` y 15 de «Liga general para correos que reenvía el cliente», desplegado en PROD el 07/12/2026 (con el cambio sin correo de confirmación).
- **La rama es igual a PROD:** lo que se despliegue en PROD también se agrega aquí.
- **Validado en PROD sin desplegar el 27/11/2026** (id `0AfUn000001S5KLKA0`): 729 componentes y 325 pruebas bien, con 90.3 % de cobertura.
- **Desplegado en PROD el 27/11/2026, de 20:07 a 20:10** (Quick Deploy `0AfUn000001S5LxKAK`): los 729 componentes, sin errores. Ver «Despliegue en PROD».
- **Contenido:** solo lo que va a PROD.
  - Lo nuevo de Cobranza y Claims se borró de la rama.
  - Lo que Cobranza o Claims modificaron regresó a la versión de PROD (`main`).
  - Los objetos estándar que solo traían diferencias de UAT también regresaron a la versión de PROD.

> - **No unir esta rama a `develop` ni a `Siniestros-en-Claims`:** les borraría Cobranza y Claims.
> - **No desplegarla a DEV ni a UAT:** les quitaría los pagos, la cobranza y Nuevo siniestro.
> - **Para revisarla se valida sin desplegar.** A esas validaciones no hay que hacerles Quick Deploy en UAT.

## Qué lleva

| Tipo | Cantidad | Tipo | Cantidad |
|---|---|---|---|
| Campos | 362 | Tipos de registro | 14 |
| Clases Apex | 83 (42 de prueba) | Reglas de validación | 14 |
| Componentes LWC | 36 | Flujos | 11 |
| Documentos (logos de correos) | 16 | Prompts de IA | 10 |
| Formatos de página | 15 | Vistas de lista | 10 |
| Objetos (los 5 nuevos, Póliza y Cobertura de producto) | 7 | Formatos compactos | 8 |
| Plantillas de correo (carpeta Empresas) | 7 | Conjuntos de permisos | 5 |
| Perfiles (solo lo nuevo) | 4 | Listas de valores (globales 3, estándar 4) | 7 |
| Otros (páginas VF, triggers, proceso de ventas, permisos, pestaña, páginas, menú, contenido del sitio, acciones, etc.) | 23 | **Total** | **632** |

Esto cubre:
- Pólizas empresariales: asegurados, vehículos y ubicaciones, movimientos, solicitudes, seguimiento y correos a asegurados.
- Crear Póliza y Crear Oportunidad, con el comparativo.
- Gestión comercial.
- Vigencias, renovación y avisos.
- El Sitio de Empresas: controladores, LWC, menú de navegación y el contenido del sitio (`ExperienceBundle` `Avanza_Empresas1`, recuperado de UAT sin la página «mis-pagos»).

## Qué queda fuera

- **Cobranza:**
  - Pagos y pólizas de MuleSoft, planes de pago y cuotas, conciliación y estatus de la aseguradora.
  - Reporte Cartera vencida.
  - Permisos `Cobranza_*` y `MuleSoft_*`.
  - Triggers de pagos y de la póliza.
  - Los flujos `Bloquear_Closed_Won_Sin_Pago_Reconocido` y `Cerrada_Ganada_Automatico`; este último se queda en PROD como está.
  - Los conjuntos de valores `IPolicy*`.
- **Claims:**
  - Tipos de registro, campos, páginas y rutas de Claim.
  - Nuevo siniestro y los avisos de siniestros.
  - Los reportes de Siniestros.
  - Los permisos `Siniestros_*`.
- **Piezas mixtas:**
  - Los campos `collectionPaymentStatus__c`, `collectionNextDueDate__c` y `sourceIsCollective__c`.
  - La regla `PremiumFieldsRequired` y el tipo de registro `Insurance_Policy` de la póliza.
  - La página `P_liza_de_registro`.
  - Las clases sin uso `PdfOpportunityController` (con su prueba) y `QuoteComparisonController`.
- **Configuración de los objetos estándar** Cuenta, Contacto, Oportunidad, Cuenta persona, Producto, Cotización, Rol de contacto de oportunidad y Partida de cotización. Era el estado de UAT encima del de PROD:
  - Cambiaba la compartición de Cuenta, Contacto y Oportunidad a Privado o controlada por la cuenta.
  - A la Oportunidad le quitaba su página asignada y el historial de campos.
  - Sus campos, tipos de registro, vistas y reglas sí van, por separado.
- **Las 4 reglas de duplicados y las reglas de coincidencia de Contacto y Cuenta persona:** son las estándar, traídas de UAT en mayo, sin cambios nuestros.

## Piezas de Cobranza que sí van

Lo nuestro las usa y no tienen lógica de cobranza:
- Los campos del vehículo en CustomerProperty: `Carroceria__c`, `Color__c`, `Motor__c`, `Servicio__c`, `TarifaAseguradora__c`, `TipoVehiculo__c` y `Uso__c`.
- El conjunto de permisos `Vehiculos_FSC`.
- Los campos de la póliza `nextPolicy__c` y `termPeriod__c`.
- La acción `InsurancePolicy.Enviar_Correo`.
- El permiso `Senalar_Oportunidad_Por_Reversa`.

## Ajustes hechos en esta rama

**Sin Cobranza ni Claims**

| Pieza | Ajuste |
|---|---|
| `PortalPolizasController` y `PortalPolizasPestanas` | Ya no leen cuotas ni campos de Cobranza; el Dashboard manda `conPagos` en false y Pagos regresa sin cuotas |
| LWC `portalPolizas`, `portalDashboard` y `portalInicio`, y el menú del sitio | Sin la pestaña Pagos, sin Por pagar, Vencido ni Pagado, sin las gráficas ni la lista de pagos, sin el acceso a Pagos ni la opción Pagos del menú |
| LWC `movimientosColectivo`, `movimientosFlotilla` y `movimientosUbicaciones` | Sin el botón ni la ventana de Nuevo siniestro |
| Página `Insurance_Policy_Record_Page` | Sin las pestañas Pagos y Siniestros, sin las secciones Cobranza y Prima desalineada, y sin los campos de la aseguradora |
| Formato, formato compacto y vista de la póliza | Sin las secciones, campos y listas relacionadas de Cobranza |
| `AvisoRenovacionPoliza` | «Vigente» y «Cancelado» directos, sin `PolicyStatusService` |
| 3 pruebas que usaban `CollectionsTestDataFactory` | Usan la clase nueva `DatosPruebaPolizas`, sin planes de pago |
| Pruebas del sitio | Comprueban que sin Cobranza no haya pagos |
| Perfiles `Admin` y los 3 de comunidad | Solo lo nuevo: acceso a las 4 clases del sitio (comunidad) y 3 campos (Admin) |

**Para que el paquete se pueda desplegar**

Esto lo encontró la validación en UAT.

| Pieza | Ajuste |
|---|---|
| Tipos de registro `Oportunidades`, `Oportunidad_Colectiva`, `Oportunidad_Individual`, `Product` y `Quote` | Tenían el XML mal cerrado desde que se agregó el ramo Mascotas (26/10); ya no se podían desplegar. Corregido |
| Esos mismos tipos de registro | En las listas rediseñadas solo muestran los valores nuevos (ver «Decisiones aplicadas») |
| Tipo de registro `Insurance_Policy_Asset` | Sin el formato compacto `Insurance_Policy_Asset`, que no existe |
| Formato de Cuenta persona | Sin el botón `ScheduleAppointment`, que no existe |
| Reglas `Business_Account`, `Person_Account` y `Phone_Format` (Cuenta), y `Bloqueo_quotes_si_existe_aceptada`, `No_change_status` y `No_permite_aceptado` (Cotización) | Inactivas, como en UAT, donde se probó todo; en el repositorio venían activas |
| Manifiesto | API 68.0: el flujo `Set_PriceBook` está guardado en 68.0 |

Esto lo encontró la validación en PROD del 27/11/2026.

| Pieza | Ajuste |
|---|---|
| Tipos de registro de cuenta (`Business_Account`, `Default_Account`, `Person_Account` y `PersonAccount`) | Sin el Tipo «Financial» y sin las listas Ownership y Rating, que no existen en PROD |
| Tipo de registro `Contact` | Sin las listas GenderIdentity, Pronouns y LeadSource, que no existen en PROD |
| Tipo de registro `Oportunidad_Colectiva` | Sin «Platica Luxoft» ni «Siniestro Luxoft» en Mercado, que en PROD están inactivos |
| Formato `AccountFinancialSummary` y relación `Relaciones_del_cliente` | Fuera del paquete: sus objetos (Resumen financiero de cuenta y Relación entre cuentas) no están activados en PROD |
| `Opportunity.Agente_Relacionado__c` | El filtro sigue opcional, como en PROD, aunque ya excluye «Descartado» e «Inactivo». Obligatorio da un error interno de Salesforce: hay 383 oportunidades ligadas a agentes así (374 «Inactivo» y 9 «Descartado»). Conserva el historial de cambios del campo, que la rama le quitaba |
| Página `Insurance_Policy_Record_Page` | Sin la pestaña Vigencias: su componente `policyTerms` es de Cobranza (lee las cuotas) |
| Formato de oportunidad | Sin la acción Enviar correo en la lista de pólizas, porque la acción no existía aún en PROD. Se volvió a poner después del despliegue, el 27/11/2026 |
| `BienvenidasPoliza`, `BienvenidaPolizaTest`, `PdfProcessorController` y `TriggerControlTest` | Se agregaron al manifiesto: cambiaron respecto a PROD y faltaban. Sin ellas corría la prueba vieja de PROD, que crea una oportunidad con Ramo «Auto», valor que los tipos de registro nuevos ya no aceptan |
| `CorreoOportunidadIATest` | La fecha de pago de prueba va a mediodía local; a medianoche GMT, en la zona horaria de México caía un día antes |
| `PortalPolizasPestanasTest` | Sube el documento de prueba solo con el sitio publicado; uno en construcción no tiene miembros y no acepta archivos |
| Contenido del sitio | Entró al paquete para que el menú encuentre sus páginas, sin la ruta ni la vista «mis-pagos» |

El LWC `portalPagos` va en el paquete porque compila, pero no se llega a él desde el sitio: el contenido del sitio va sin la página «mis-pagos».

## Decisiones aplicadas en esta rama

Se aplicaron las recomendaciones del plan; falta el visto bueno de Avanza.

1. **Listas rediseñadas en Gestión comercial: se conservan los valores de PROD y los tipos de registro solo muestran los nuevos.** Ningún registro de PROD se queda con un valor borrado.

   | Lista | Valores nuevos | Valores de PROD que se conservan | Total |
   |---|---|---|---|
   | Mercado de la oportunidad | 7 | 20 | 27 |
   | Plan producto | 1 | 126 | 127 |
   | Categoría GMM, Vida, Dentegra y Adicional del contacto | 9, 6, 3 y 3 | «06» en cada una | 10, 7, 4 y 4 |
   | Ramo de la oportunidad (lista propia del campo, con los mismos valores que la lista global de UAT) | 12 | 9 que tenía el campo Ramo de PROD («Gastos medicos», «Auto», «Accidentes», «Ahorro», «Retiro», «Mascota», «Transportes», «Administrativa», «Flotilla») | 21 |

   - **Tipos de registro de oportunidad:**
     - Colectiva, que solo existe en PROD, ahora muestra los valores nuevos de Ramo, Mercado y Plan producto, porque el código crea oportunidades con esos valores y las listas son restringidas.
     - En Individual y Oportunidades, Tipo muestra los valores de PROD («Existing Business» y «New Business»), no los de UAT.
   - **Familia de producto:** en PROD solo tiene «None» y ningún producto lo usa (los 110 están vacíos). El archivo se queda con los 11 valores nuevos.
2. **Etapas de la oportunidad: se conservan las de PROD y se agregan las 2 nuevas.** El proceso de ventas «Pólizas» lleva «Necesidad», «Propuesta», «Cierre», «Emitido», «Póliza», «Closed Won» y «Closed Lost», más «Gestion Comercial» y «En proceso de emision». Esas dos ya se crearon en PROD el 27/11/2026.
3. **Las 6 reglas de validación van apagadas,** como en UAT, donde se probó todo. Activarlas es otro cambio con su propia prueba.

## Riesgos que solo se ven en PROD

- **Ramo de la oportunidad queda con lista propia en PROD** y en UAT y DEV usa la lista global «Ramo». Un despliegue futuro desde develop que lleve `Opportunity.Ramo__c` va a fallar en PROD por lo mismo; ese campo hay que dejarlo fuera o igualar UAT y DEV a PROD.
- **Flujos de oportunidad que solo están activos en PROD:** `Flujo_Oportunidades_Avanza`, `Poliza_de_oportunidad`, `Oportunidad_Telefono` y `Prospecto_Oportunidad` crean pólizas de `Polizas__c` y reescriben datos de la oportunidad; en UAT están apagados. Las 325 pruebas pasaron con ellos activos, pero conviene revisarlos en el ensayo.
- **Tipo de oportunidad:** el código pone `New_Business` cuando el formulario no trae Tipo. En PROD ese valor no existe; como Tipo no es una lista restringida, se guarda igual, pero aparecerá como valor inactivo.

## Fuera del paquete

- **Carpeta de plantillas «Empresas»:** ya existe en PROD.
- **Etapas nuevas de la oportunidad:** «Gestion Comercial» y «En proceso de emision» (punto 2); ya creadas en PROD.
- **El sitio Avanza Empresas** (creado en PROD el 27/11/2026; su contenido va en el paquete). Ya tiene miembros y está publicado (ver «Despliegue en PROD»). Falta:
  - Los 3 procesos programados.
  - Las asignaciones de permisos.
- **Frecuencia de prima:** confirmar en PROD los valores que usa Crear Póliza (Mensual, Quincenal, Trimestral, Semestral, Anual).
- **Plantillas de alta, baja y cambio:** ya no son de prueba («Bienvenida GMM», «Baja GMM» y «Cambio GMM»); van en el paquete.

## Pruebas y validación en UAT

`RunSpecifiedTests` con estas 40 clases:

```
AseguradosControllerTest,AvisoMovimientoConcluidoTest,AvisoRenovacionPolizaTest,AvisoSolicitudSitioTest,BienVigenciaTest,BienvenidaPolizaTest,CensoColectivoControllerTest,CensoVehiculosControllerTest,ColectivoControllerTest,CorreoCotizacionAutoTest,CorreoOportunidadIATest,CorreosOportunidadTest,EliminarMovimientosTest,EnvioCorreoPlantillaTest,FlotillaControllerTest,JsonIaTest,MovimientosColectivoControllerTest,MovimientosFlotillaControllerTest,MovimientosUbicacionesControllerTest,OportunidadesPanelControllerTest,OpportunityComparisonPdfControllerTest,OpportunityControllerTest,OpportunityQuotesControllerTest,OtrasPolizasControllerTest,ParticipantesPolizaControllerTest,PdfOpportunityCreatorControllerTest,PolicyControllerTest,PolizaNumeroUnicoTest,PolizaVigenciasTest,PortalPolizasControllerTest,PortalPolizasMovimientosTest,PortalPolizasPestanasTest,PortalSitioControllerTest,ProductCoverageManagerControllerTest,ProductoPorSemejanzaTest,QuoteCreatorControllerTest,RenovacionGmmContributoriaTest,TriggerControlTest,VisualforcePdfRendererTest,PdfProcessorControllerTest
```

En PowerShell hay que pasarlas como lista (`$pruebas = "A,B,…".Split(",")` y luego `--tests $pruebas`). Si se mandan como un solo texto con comas, Salesforce no corre ninguna prueba.

**Validación en UAT el 27/11/2026, sin desplegar y con las decisiones aplicadas** (id `0AfcU00000CILzxSAH`):
- **Resultado:** 723 componentes sin errores (el manifiesto con los campos y reglas de cada objeto). Pasan las 325 pruebas de las 40 clases. Cobertura de 91 %; la clase más baja es `PortalSitioController` con 81 %.
- **Manifiesto de esta corrida:** `manifest/validar-uat.xml`. No lleva el proceso de ventas «Pólizas» ni los tipos de registro `Oportunidad_Colectiva`, `Oportunidad_Individual` y `Oportunidades`, porque usan valores que hay en PROD y no en UAT: la etapa «Necesidad» y el tipo «Existing Business». Además, `Oportunidad_Colectiva` no existe en UAT. Esos cuatro se comprueban en la validación de PROD. Tampoco lleva `Opportunity.Ramo__c`, que en UAT usa la lista global y no se puede cambiar a lista propia, ni el contenido del sitio, que en UAT sí tiene la página «mis-pagos».
- **Qué no cubre esta corrida:** que el código funcione sin los triggers de Cobranza. UAT los tiene y PROD no los tendrá.

Con `RunLocalTests` no pasaría, por las 52 pruebas antiguas que ya fallan en UAT.

## Validación en PROD

Solo con autorización para tocar PROD:

```
sf project deploy validate --manifest manifest/release-prod.xml --target-org AvanzaPRD --test-level RunSpecifiedTests --tests $pruebas
```

**Primera validación, 27/11/2026, sin desplegar** (id `0AfUn000001S4rJKAS`): no pasó. Hubo 72 errores en 740 componentes, y por eso no corrió ninguna prueba. Lo que no necesitaba decisión ya se corrigió en la rama (ver «Ajustes hechos en esta rama»). Lo demás se resolvió el mismo 27/11/2026, con autorización:

| Error | Qué había en PROD | Qué se hizo |
|---|---|---|
| `Product2.Aseguradora__c` no puede pasar a búsqueda | Lista de selección con 16 valores. 2 productos tenían «GNP» y los otros 108 estaban vacíos. Solo la usaba el formato de producto | Se borró el campo en PROD (despliegue `0AfUn000001S4xlKAC`). Quedó en los campos borrados como `Aseguradora_del` y el nombre quedó libre: una prueba sin guardar confirmó que la búsqueda de la rama se puede crear, así que no hizo falta borrarlo para siempre. Respaldo en `C:\Salesforce\Avanza\respaldos-prod\2026-11-27-aseguradora-producto`. **Después del despliegue:** crear la aseguradora GNP, que en PROD no existe (solo hay SMNYL e INSIGNIA LIFE), y asignársela a «Capitaliza» y «Profesional» |
| `Opportunity.Ramo__c` no puede pasar a la lista global | Lista propia del campo con 15 valores. PROD no ofrece «Promover a conjunto de valores global» para ese campo | En la rama, `Ramo__c` conserva su lista propia con los 21 valores que tiene la lista global en UAT, que incluyen los 15 de PROD. La lista global `Ramo` salió del paquete porque ningún otro campo la usa |
| Proceso de ventas «Pólizas»: no existe «En proceso de emision» | No estaban las 2 etapas nuevas | Se crearon en PROD (despliegue `0AfUn000001S4uXKAS`): «Gestion Comercial» (40 %) después de «Propuesta» y «En proceso de emision» (75 %) después de «Emitido», abiertas y en Canalización, como en UAT. Las 6 etapas inactivas siguen igual |
| Menú `SFDC_Default_Navigation_Avanza_Empresas`: no existe el sitio | No existía el sitio «Avanza Empresas» | Se creó en PROD con la plantilla Customer Service y el prefijo `empresas`, como en UAT. Quedó en construcción, sin publicar y sin contenido; se publicó después del despliegue (ver «Pendiente en PROD», punto 4) |
| `Opportunity.Agente_Relacionado__c`: error interno de Salesforce | El filtro es opcional y solo excluye «Descartado». La rama lo hace obligatorio y excluye también «Inactivo», que sí existe en PROD | Se repitió; el filtro queda opcional (ver «Ajustes hechos en esta rama») |

Una prueba sin guardar en PROD de los campos de la oportunidad, sus 3 tipos de registro, el proceso de ventas «Pólizas» y el formato compacto `Financial_Opportunities` pasó con los 29 componentes.

**Siguientes validaciones, el mismo 27/11/2026:**

| Id | Resultado | Qué se corrigió después |
|---|---|---|
| `0AfUn000001S55pKAC` | 4 errores en 724 componentes; no corrieron pruebas | El filtro del agente, la pestaña Vigencias de Cobranza, la acción de correo del formato de oportunidad y el contenido del sitio, que el menú necesita |
| `0AfUn000001S5CHKA0` | 725 componentes bien; 319 de 323 pruebas | La zona horaria de `CorreoOportunidadIATest` y el documento de `PortalPolizasPestanasTest` |
| `0AfUn000001S5DtKAK`, `0AfUn000001S5FVKA0` y `0AfUn000001S5H7KAK` | 321 de 323 pruebas | Fallaba `BienvenidaPolizaTest`, que no estaba en el manifiesto, así que corría su versión vieja de PROD. Se agregaron esa clase, `BienvenidasPoliza`, `PdfProcessorController` y `TriggerControlTest`. En la primera de las tres hubo un registro de depuración temporal en PROD, ya borrado (las pruebas de un despliegue no generan log) |
| **`0AfUn000001S5KLKA0`** | **Pasó: 729 componentes, 325 pruebas bien y 90.3 % de cobertura.** Las clases más bajas tienen 81 % (`PortalSitioController` y `PdfProcessorController`) | Nada. Este id sirve para el Quick Deploy durante 10 días |

Los otros errores vienen de esos:
- **De `Aseguradora__c`:** 42 clases no compilan porque usan `Aseguradora__r`. De ahí fallan los LWC, la página de la póliza, el flujo de solicitudes, los perfiles y conjuntos de permisos, el filtro de `Quote.Product__c` y, probablemente, la acción de correo en el formato de oportunidad.
- **De `Ramo__c`:** los tipos de registro `Oportunidad_Individual` y `Oportunidades` no encuentran «Mascotas».

## Despliegue en PROD

**Quick Deploy el 27/11/2026, de 20:07 a 20:10** (id `0AfUn000001S5LxKAK`, con la validación `0AfUn000001S5KLKA0`): los 729 componentes, sin errores. Lo pidió el usuario sabiendo que seguían pendientes el visto bueno de Avanza a las decisiones, el ensayo en un sandbox copiado de PROD y las plantillas finales.

- **Respaldo para la reversa:** antes del despliegue se recuperó de PROD la versión anterior de todo lo del manifiesto, en `C:\Salesforce\Avanza\respaldos-prod\2026-11-27-antes-del-quick-deploy`. Tiene los 154 componentes que ya existían; los demás eran nuevos.
- **Revisión en PROD después del despliegue:** están las clases del sitio y de pólizas, los 5 objetos nuevos y los triggers `BienPolizaVigenciaTrigger` y `PolizaReglasTrigger`, activos. Las 6 reglas quedaron apagadas y el menú del sitio quedó en la red «Avanza Empresas», que entonces seguía en construcción y se publicó después (punto 4 de «Pendiente en PROD»).
- **Campos sin acceso:** de los 198 campos nuevos, 195 quedaron sin lectura para el perfil Administrador, porque el perfil del paquete solo llevaba lo nuevo. Se agregó el conjunto de permisos `Polizas_Sitio_Empresas_Campos` («Pólizas y Sitio de Empresas: campos nuevos», despliegue `0AfUn000001S5PBKA0`). Da lectura en 194 campos y edición en 190; los 4 restantes son fórmulas. Deja fuera 4 campos obligatorios, que no admiten permiso. Además da crear, leer, editar y borrar en los 5 objetos nuevos. Está asignado a los 2 administradores activos (Abraham Gonzalez y Administrador Avanza); falta asignarlo a los demás usuarios internos que operen pólizas y cotizaciones. Su archivo está en `force-app/main/default/permissionsets/` y no está en `release-prod.xml`, porque se desplegó aparte.

**Pendiente en PROD:**
1. ~~Crear la aseguradora GNP y asignársela a «Capitaliza» y «Profesional».~~ Hecho el 27/11/2026: GNP es `a0uUn00000CrAC1IAN` y ya está en los 2 productos.
2. ~~Volver a poner la acción Enviar correo en la lista de pólizas del formato de oportunidad.~~ Hecho el 27/11/2026 (despliegue `0AfUn000001S5SPKA0`); el formato de la rama ya la trae otra vez.
3. Asignar los conjuntos de permisos (hoy sin asignar): a los internos, `Polizas_Sitio_Empresas_Campos`, `Portal_Polizas_Vista_Previa`, `Censo_Colectivo`, `Vehiculos_FSC` y `Logos_Correos`; a los usuarios del sitio, `Portal_Polizas_Cliente`.
4. ~~Sitio «Avanza Empresas»: miembros, usuario invitado, licencias y publicarlo.~~ Hecho el 27/11/2026, con respaldo previo en `C:\Salesforce\Avanza\respaldos-prod\2026-11-27-sitio-empresas`:
   - **Miembros, como en UAT** (despliegue `0AfUn000001S5U1KAK`): los perfiles Administrador, Standard Partner Community, Partner Community User y Partner Community Avanza, y el conjunto `Reportes_y_tableros`. Entran los 28 usuarios de empresas que ya usan el sitio Avanza Seguro, con su misma clave. No ven sus pólizas hasta que se les asigne `Portal_Polizas_Cliente` (punto 3).
   - **Correo de bienvenida apagado**, como en UAT, para que no les llegara nada a esos 28 usuarios.
   - **Publicado** (trabajo `08PUn00000lueniMAA`) **y activo** (despliegue `0AfUn000001S5VdKAK`) en https://avanzaseguro.my.site.com/empresas.
   - **Remitente:** se cambió a info@avanzaseguro.com. Salesforce mandó un correo de verificación a esa dirección; hasta que se confirme, el sitio sigue mandando desde sergio.uribe@volestra.com. En UAT se queda sergio.uribe@volestra.com.
   - **Usuario invitado:** su perfil es igual al de UAT (sin objetos ni clases); no hubo que cambiar nada.
   - **Licencias Partner Community:** quedan 19 libres de 47.
5. ~~Plantillas de alta, baja y cambio: siguen como «Prueba V1»; un movimiento real las mandaría a asegurados.~~ Hecho el 27/11/2026 (despliegue `0AfUn000001S5YrKAK`). Ahora son «Bienvenida GMM», «Baja GMM» y «Cambio GMM». Se les quitaron:
   - la franja «CORREO DE PRUEBA» y el «(PRUEBA)» del asunto;
   - en la bienvenida, las secciones de condiciones generales, red dental y red de visión, y el enlace al video, que no tenían enlace.

   Las de prueba se borraron. Lo mismo se hizo en DEV y UAT, desde Siniestros-en-Claims.
6. Decidir si se programa el aviso de renovación.
7. Visto bueno de Avanza a las decisiones de listas, etapas y reglas, que ya están en PROD.
8. **Activar los flujos del paquete.** Encontrado el 04/12/2026: los 11 flujos se desplegaron como borrador (versión 1) y en PROD ninguno tiene versión activa. Nueve van activos en la rama:
   - `Enviar_Correo_InsurancePolicy`, que es el de la acción Enviar correo de la póliza;
   - `Solicitud_Movimientos_Aviso`;
   - `Enviar_Correo_Oportunidad`;
   - `Cambia_oportunidad_a_proceso_emision`;
   - `Set_PriceBook`, `Coverages_QLI_Product`, `Create_Quote_Line_Items_to_Quote`, `Quote_Stage_Accepted` y `Update_Quote_OppValues`, de cotizaciones.

   `Change_Quotes_Status` y `Create_Insured_Policy` van obsoletos en la rama; para ellos no hay que hacer nada.

## Cambios en PROD después de la liberación

Del 30/11 al 04/12/2026 se hicieron en PROD 44 despliegues más, todos con el usuario Administrador Avanza: desde `0AfUn000001S8gPKAS` hasta `0AfUn000001SLddKAG`. Entre todos tocaron 69 componentes.

El 04/12/2026 la rama se igualó a PROD. De cada archivo se tomó la versión que está en PROD:
- **Si hay un commit con el mismo contenido**, se tomó ese archivo tal cual. Vienen de `claude/vibrant-poitras-b05536`, `claude/affectionate-villani-889a3d`, `claude/clever-elion-67d01a`, `claude/vigorous-brattain-014f90`, `claude/baja-gmm-sin-ligaduras`, `claude/plantilla-por-cliente` y `Siniestros-en-Claims`.
- **Si ningún commit coincide**, porque se desplegó armado a mano, se tomó el archivo de PROD. Son:
  - `EndosoPoliza`, `MovimientosColectivoController` y su prueba;
  - los LWC `movimientosColectivo`, `movimientosFlotilla`, `movimientosUbicaciones` y `portalPolizas`;
  - `PortalPolizasController` y su prueba;
  - la plantilla `Bienvenida_GMM_Foxconn`, la app `Avanza_Seguro`, la página `Contact_Record_Page2`, el formato `Account-Account Layout`, y la cola `MIAW_Queue` con su enrutamiento.

Lo que trajeron:
- **Movimientos de asegurados, vehículos y ubicaciones:**
  - Los archivos con miles de altas se aplican en lotes de 300 (LWC nuevo `aplicarEnLotes`). Antes fallaban con «Too many DML rows: 10001».
  - Si un lote falla, se muestra el error real.
  - El correo de un dependiente sin contacto se omite.
  - Un nombre sin certificado ni fecha de nacimiento ya no se propone como alta.
  - Las tablas son más rápidas con miles de registros.
  - La antigüedad del censo llega al asegurado (campo nuevo `GroupCensusMember.Fecha_Antiguedad__c`).
- **Correos a asegurados:**
  - Se usa primero la plantilla del cliente y, si no hay, la del ramo (`PlantillaCorreo`).
  - Con más de 100 asegurados, el envío sigue en segundo plano (`EnvioCorreosAseguradosBatch`).
  - Antes de enviar se revisa el cupo diario de correos, y se puede enviar solo a los siguientes 100.
  - Hay un correo al cliente cuando se concluye la solicitud (`AvisoMovimientoConcluido`, plantilla `Movimiento_Concluido_Cliente`).
- **Plantillas:**
  - «Baja GMM» y «Cambio GMM» tienen el diseño final.
  - «Bienvenida GMM» se renombró en PROD a «Bienvenida GMM FOXCONN» (`Bienvenida_GMM_Foxconn`), con las ligas de Foxconn escritas en la plantilla. Ya no hay una bienvenida general del ramo.
  - Hay 22 imágenes nuevas en la carpeta Correos Avanza.
- **Adjuntar documentos de varios asegurados:** se suben por lotes y a quién es cada archivo se detecta con un índice (`ArchivosAseguradoVisibilidad`, `ContentDocumentLinkTrigger` y `clasificadorArchivos`).
- **Sitio de empresas:**
  - El logo es el de las plantillas (recurso `Portal_Logo_Avanza`).
  - «Mis pólizas» sale ordenada en el inicio.
  - El listado de pólizas ya no muestra primas (`portalPolizas` y `PortalPolizasController`).
- **Lector de carátulas:** guarda la categoría de la carátula (campo nuevo `InsurancePolicy.Categoria__c`, `policyCreator` y el prompt `Analizador_Poliza_Auto`). En una póliza sin oportunidad, la empresa contratante ya no se crea como asegurado (`PolicyController`).
- **Oportunidades:** cambios en `colectivoPersonas` y `opportunityCreator`.
- **Desplegados el 30/11 y el 01/12, sin commit en git:**
  - la página `Contact_Record_Page2`;
  - la cola `MIAW_Queue` con su enrutamiento `MIAW_Routing_Config`;
  - el formato `Account-Account Layout`;
  - la app `Avanza_Seguro`;
  - `Opportunity.Prima_Total__c`, que ya no es obligatorio.
- **Perfiles:** Administrador y «Avanza Operativo» tienen lectura y edición en `Categoria__c`, `Fecha_Antiguedad__c` y `Prima_Total__c`. «Avanza Operativo» es nuevo en la rama y solo lleva eso.
- **Desplegado el 04/12/2026 después de igualar la rama** (`0AfUn000001SMTFKA4`, 3 componentes, 14 de 14 pruebas):
  - El envío de correos a asegurados ya no omite a nadie por el peso de sus adjuntos. Antes, cuando la suma de los archivos de una llamada pasaba de 4 MB, al resto se le avisaba «sus archivos pesan más de 4 MB». Ahora se cargan en memoria hasta 3 MB por llamada y los demás se adjuntan por referencia al archivo (`setEntityAttachments`), en `ParticipantesPolizaController`.
  - Al enviar correos, la ventana muestra una barra de avance; en los envíos en segundo plano, el aviso también la trae (`movimientosColectivo`).
- **Desplegado el 04/12/2026** (`0AfUn000001SMY5KAO`, solo `movimientosColectivo`): la ventana de Enviar correo ya no se traba al escribir.
  - La tabla de atrás ya no se vuelve a armar en cada tecla.
  - A quién se envía, la plantilla de cada uno y las bajas se calculan una vez.
  - Lo que se escribe en las copias y en los correos de las bajas se aplica al dejar de escribir.
- **Desplegado el 04/12/2026** (`0AfUn000001SMZhKAO`, 5 componentes, 35 de 35 pruebas): carga de movimientos con dependientes cuyo titular no viene en el archivo.
  - El dependiente se liga al titular vigente de la póliza con su mismo certificado, aunque traiga sufijo (102614-01). Cambiaron `MovimientosColectivoController`, `clasificadorArchivos` y `censoColectivo`.
  - Si no hay titular con ese certificado o hay más de uno, el dependiente no se propone. Tampoco se propone un titular nuevo con el certificado de uno vigente: no hay dos titulares por certificado. `movimientosColectivo` muestra el motivo.
- **Desplegado el 04/12/2026** (`0AfUn000001SMmbKAG`, 6 componentes, 6 de 6 pruebas): plantilla «Carta remanente GMM FOXCONN» (`Empresas/Carta_Remanente_GMM_Foxconn`), solo para Foxconn, para enviarla desde un flujo.
  - **Imágenes nuevas:** `Correo_GMM_Hero_Carta_Remanente`, `Correo_GMM_Icono_Billete` y `Correo_GMM_Ejemplo_Finiquito_Gnp`.
  - **Envío desde un flujo:** la acción «Enviar correo con plantilla» (`EnvioCorreoPlantilla`) ahora llena los marcadores `{{...}}`: NOMBRE y NOMBRE_ASEGURADO salen del contacto, y POLIZA, CONTRATANTE y ASEGURADORA de la póliza.
  - **Datos creados a mano en PROD (no son metadatos):**
    - el archivo «Carta remanente GNP» (`068Un00000iMTYKIA4`), que es el Word de la carta;
    - su liga pública de descarga;
    - el documento de tipo liga `Correo_GMM_Liga_Carta_Remanente` (`015Un00000B7zJmIAJ`) en Correos Avanza, que es el `{{LINK_CARTA_REMANENTE}}` del botón «Descargar carta remanente».
  - **Para cambiar la carta:** se sube una nueva versión del mismo archivo y la liga sigue sirviendo, porque apunta a la última versión.
- **Desplegado el 04/12/2026** (`0AfUn000001SMrRKAW`, 4 componentes, 3 de 3 pruebas): flujo programado «Envío carta remanente Foxconn» (`Envio_Carta_Remanente_Foxconn`). Quedó **sin activar** (borrador v1).
  - **Cuándo corre:** una sola vez. El inicio provisional es el 07/12/2026 a las 09:00; hay que confirmar fecha y hora en Flow Builder antes de activarlo.
  - **Qué hace:** llama a la acción `EnvioPlantillaCliente`, que lanza `EnvioPlantillaClienteBatch` en lotes de 50 con la plantilla `Carta_Remanente_GMM_Foxconn`.
  - **A quién:** a los titulares vigentes con correo de las pólizas de GMM vigentes de Foxconn y sus filiales, un correo por dirección y sin correos genéricos (unos 2,830).
  - **Al terminar:** deja una tarea en la cuenta Foxconn con el resumen.
  - **Qué no toca:** no marca el correo del asegurado como enviado ni concluye movimientos.
- **Desplegado el 04/12/2026** (`0AfUn000001SNAnKAO`, 4 componentes, 4 de 4 pruebas): el flujo ahora es «Envío carta remanente Foxconn - PCE Paragon». Sigue **sin activar** (borrador). Cambiaron `EnvioPlantillaCliente`, `EnvioPlantillaClienteBatch`, su prueba y el flujo (commit `a5a456f1`).
  - **A quién:** solo a las pólizas de GMM vigentes de PCE PARAGON SOLUTIONS (MEXICO) SA DE CV (`001Un00000u713yIAA`: GMG-27887, GMG-27888 y GMG-27889), unos 1,360 titulares. El cliente va como Id de la cuenta, para no depender de cómo se escriba el nombre. Por eso en DEV y UAT no encuentra a nadie.
  - **Al terminar:** deja la tarea en la cuenta de PCE Paragon y manda el resumen a abraham.gonzalez@avanzaseguro.com, con copia a sergio.uribe@volestra.com. El resumen lleva adjunto «Resumen envío Carta_Remanente_GMM_Foxconn.csv», con la póliza, el certificado, el titular, el correo y el resultado de cada uno (enviado, no enviado u omitido, y por qué).
  - **Después:** la versión del batch con las respuestas a los botones (sección «Respuestas a los botones de los correos») conserva todo esto.
  - **Activado el 04/12/2026** a mano en Flow Builder, para correr ese mismo día a las 17:30 (hora de la Ciudad de México). En la rama quedó igual: activo, 04/12/2026 17:30.
- **Desplegado el 04/12/2026** (`0AfUn000001SNFdKAO`, 1 componente, 6 de 6 pruebas de `EnvioPlantillaClienteTest`): flujo «Envío carta remanente Foxconn - INGRASYS y FII AMC» (`Envio_Carta_Remanente_Foxconn_Ingrasys_FII`), el mismo proceso que el de PCE Paragon.
  - **Activo**, de una sola vez, el 05/12/2026 a las 02:00 (hora de la Ciudad de México; el trabajo programado dice 08:00 GMT). PROD lo dejó en borrador al desplegarlo y se activó con la API de Tooling (`FlowDefinition` `300Un00000y1BwXIAU`, versión 1).
  - **A quién:** lanza dos envíos, uno por cuenta: INGRASYS TECHNOLOGY MEXICO SA DE CV (`001Un00000u77apIAA`, GMG-27890, unos 1,503 titulares con correo) y FII AMC MEXICO S DE RL DE CV (`001Un00000u9Y5TIAU`, GMG-27891, 3).
  - **Al terminar:** cada envío deja su tarea en su cuenta y manda su resumen con CSV a abraham.gonzalez@avanzaseguro.com, con copia a sergio.uribe@volestra.com.
  - **Cupo de correos:** el límite diario de 5,000 se cuenta por día GMT, así que a las 02:00 ya empezó un día nuevo.
  - **En DEV y UAT** está en borrador: ahí esas cuentas no existen.
  - **Manifiestos:** se agregó el flujo. `release-prod.xml` tiene 705 componentes y `validar-uat.xml` 699.
- **Desplegado el 07/12/2026: archivos de los dependientes en «Adjuntar documentos».** En GMG-27887 los CERT y TARJ de dos dependientes (Julián Jáquez y Kael Muñoz) no se veían, y se subieron tres veces.
  - **Causa 1:** el PDF de un dependiente trae el RFC de su titular, y la detección por contenido mandaba el archivo solo al titular aunque el nombre del archivo fuera del dependiente. Ahora, si el nombre del archivo y el contenido señalan a personas de la misma familia, manda el nombre del archivo (`detectar` y `mismaFamilia` en `movimientosColectivo`). El texto de la ventana ya no dice que solo se adjunta a titulares.
  - **Causa 2:** `contarArchivos` (`MovimientosColectivoController`) leía los archivos con `LIMIT 2000`, y además ContentDocumentLink solo responde por los primeros 2000 Ids de un `IN`. En GMG-27887 (2,480 asegurados y 1,311 contactos, unos 4,970 enlaces) solo 2,000 asegurados mostraban su clip. Ahora consulta por bloques de 1000 Ids, solo con los Ids de los documentos: 2,477 de 2,480 muestran archivos (CPU 1.3 s, heap 2.9 MB).
  - **PROD:** validación `0AfUn000001SPZBKA4`, Quick Deploy `0AfUn000001SPcPKAW` (la clase y el LWC, 35 de 35 pruebas). Después, validación `0AfUn000001SPe1KAG` y Quick Deploy `0AfUn000001SPhFKAW` (la clase con los bloques, 35 de 35 pruebas). Antes, PROD tenía la clase y el LWC iguales a la rama; respaldo en `C:\Salesforce\Avanza\respaldos-prod\2026-12-07-antes-de-archivos-dependientes`.
  - **DEV** (`0AfVE00000Qoop30AB`, `0AfVE00000QopwP0AR`) **y UAT** (`0AfcU00000Ca7GzSAJ`, `0AfcU00000Ca7iPSAR`): lo mismo, con 35 de 35 pruebas.
  - **Datos en PROD:** se ligó el CERT de Julián (`069Un00000i29p3IAA`) a su registro (`0aoUn000001f1VpIAI`) y la TARJ de Kael (`069Un00000i26rEIAQ`) al suyo (`0aoUn000001f1VqIAI`). De los tres intentos se quedaron los documentos del tercero (18:28 UTC). Se borraron las 9 copias de los dos primeros (18:16 y 18:20 UTC): `069Un00000i27TtIAI`, `069Un00000i1w5TIAQ`, `069Un00000i1uy7IAA`, `069Un00000i27SHIAY`, `069Un00000i1xRNIAY`, `069Un00000i1lrjIAA`, `069Un00000i1n72IAA`, `069Un00000i28L7IAI` y `069Un00000i28JVIAY`. Están en la papelera de reciclaje 15 días. En la póliza queda un solo «0000102614_GMG-27887_Listado» (`069Un00000i1nn0IAA`).
  - **Pestaña Participantes:** `ParticipantesPolizaController.archivosDe` tenía el mismo `LIMIT 2000` y el mismo `IN`, y solo 762 participantes de GMG-27887 mostraban archivos. Ahora consulta por bloques de 1000 Ids y sin tope. `getDatos` pide la versión ligera `archivosDe(ids, false)`, sin `creado` ni `descripcion`. El correo a asegurados y `MovimientosColectivoController` siguen con la versión completa. Resultado en PROD: 2,477 de 2,480 participantes con archivos (4,962 documentos), heap 4.2 MB, CPU 1.5 s y respuesta de unos 4.3 MB.
    - **PROD:** validación `0AfUn000001SPirKAG` y Quick Deploy `0AfUn000001SPkTKAW`, con 64 de 64 pruebas (ParticipantesPolizaControllerTest, MovimientosColectivoControllerTest y PortalPolizasPestanasTest). Antes, la clase en PROD era igual a la rama. Respaldo en `C:\Salesforce\Avanza\respaldos-prod\2026-12-07-antes-de-archivos-participantes`.
    - **DEV** (`0AfVE00000Qokwk0AB`) **y UAT** (`0AfcU00000Ca8JVSAZ`): lo mismo, con 64 de 64 pruebas.

Los manifiestos suman los 40 componentes nuevos y cambian `Empresas/Bienvenida_GMM` por `Empresas/Bienvenida_GMM_Foxconn`. Quedan así:

| Manifiesto | Antes | Ahora |
|---|---|---|
| `release-prod.xml` | 632 | 671 |
| `validar-uat.xml` | 626 | 665 |

**Comprobación:**
- **Comparación:** se recuperó de PROD todo lo del manifiesto y lo desplegado después. Ahora coinciden 798 de los 1,097 archivos, contra 758 antes. Todo el código y las plantillas de esos despliegues coinciden con PROD. Las diferencias que quedan ya estaban el 27/11 y solo son de cómo Salesforce devuelve el XML: el encabezado, `<trackHistory>`, el orden de los permisos y los prompts sin el texto de sus versiones. También quedan los flujos en borrador (punto 8 de «Pendiente en PROD»).
- **Validación en UAT sin desplegar** (`0AfcU00000CUYOjSAP`):
  - **Componentes:** los 68 compilan sin errores.
  - **App `Avanza_Seguro`:** quedó fuera porque usa páginas que solo existen en PROD, como `Cuentas_Avanza` (intento `0AfcU00000CUYJtSAP`).
  - **Pruebas:** 41 de 126 fallan en UAT porque allá está `PolicyCurrencyService`, de Cobranza, que exige moneda en la póliza. En PROD no existe, y estas mismas versiones pasaron sus pruebas al desplegarse ahí.

## Respuestas a los botones de los correos

Hecho el 04/12/2026. **Desplegado en DEV** (`0AfVE00000Qmu7N0AR`) **y en UAT** (`0AfcU00000CVLvjSAH`), con 10 de 10 pruebas en cada uno. Ese mismo día otra sesión desplegó en DEV, UAT y PROD su versión de `EnvioPlantillaClienteBatch` (resumen por correo con CSV y cliente por Id) sin esta lógica. Se volvió a poner encima de esa versión y se desplegó el batch con su prueba en DEV y UAT (11 de 11 pruebas). Sirve para saber qué asegurado dio clic en «Contrata aquí» o en «Cancela aquí» del correo del derecho de conversión de Luxoft.

**Desplegado en PROD el 04/12/2026** (validación `0AfUn000001SNCPKA4`, Quick Deploy `0AfUn000001SNE1KAO`): 27 componentes (los 25 de los manifiestos más `EnvioPlantillaClienteBatch` y su prueba), 11 de 11 pruebas.
- **Antes:** PROD tenía el batch, su prueba y `EnvioPlantillaCliente` iguales al commit `a5a456f1`, y nada de lo demás. Respaldo en `C:\Salesforce\Avanza\respaldos-prod\2026-12-04-antes-de-respuestas-correo` (con el `despliegue.xml` que se usó).
- **Después:** `Respuestas_Correo` quedó asignado a Administrador Avanza. La página `https://avanzaseguro.my.site.com/empresas/RespuestaCorreo` abre sin sesión, en español y con `&l=en` en inglés; con un código que no existe muestra «Esta liga no es válida». No se crearon registros de prueba en PROD: guardar la respuesta se probó en DEV y UAT.

- **Plantillas:** «Derecho de conversión LUXOFT (español)» y «(inglés)» (`Empresas/Derecho_Conversion_Luxoft_ES` y `_EN`), con el texto de los PDF y el diseño de los correos de GMM. Se envían con la acción `EnvioPlantillaCliente` (cliente Luxoft, ramo GMM), igual que la carta remanente de Foxconn.
- **Una liga por correo:** los botones son los marcadores `{{LINK_RESPUESTA_CONTRATAR}}` y `{{LINK_RESPUESTA_CANCELAR}}`. Al enviar, `EnvioPlantillaClienteBatch` crea un registro de **Respuesta a correo** (`Respuesta_Correo__c`) por correo, con un código aleatorio de 32 caracteres, el contacto, la póliza, el contratante, el certificado, la plantilla y la fecha de envío. Si el correo no sale, su registro se borra. Las plantillas sin esos marcadores se envían igual que antes.
- **Página pública:** `RespuestaCorreo`, en el sitio Avanza Empresas (`https://…/empresas/RespuestaCorreo?t=<código>&o=Contratar`). Al abrirse no guarda nada, porque los filtros de correo corporativo abren las ligas solos. Pide confirmar y guarda al dar clic en **Confirmar**. Si el asegurado cambia de opinión, queda la última respuesta y el campo Historial guarda todas. Con `&l=en` (plantilla en inglés), la página sale en inglés. Una liga alterada o inventada muestra «Esta liga no es válida».
- **Usuario invitado:** al perfil «Avanza Empresas Profile» solo se le agregó la página `RespuestaCorreo` y la clase `RespuestaCorreoController`. El archivo del perfil en la rama solo lleva eso. La clase es sin sharing y solo llega al registro de su código.
- **Para consultarlo:** pestaña «Respuestas a correos», con las vistas Todas, Quieren contratar, Quieren cancelar y Sin respuesta. Los reportes salen del tipo estándar del objeto. Hace falta el conjunto de permisos **`Respuestas_Correo`**, que da lectura y permite corregir la respuesta a mano. En DEV y UAT ya está asignado a Administrador Avanza.
- **Falta en PROD:** asignar `Respuestas_Correo` a quien más vaya a consultar.

### Flujo de envío de Luxoft

Hecho el 04/12/2026. Luxoft (`Luxoft Mexico, S.A. de C.V.`, cuenta `0018a00001u6uMSAAY` de PROD) no tiene pólizas en Salesforce, así que por ahora el correo no va a los asegurados: el usuario pidió mandar las dos plantillas solo a abraham.gonzalez@avanzaseguro.com con copia a sergio.uribe@volestra.com.

- **Flujo:** «Envío derecho de conversión Luxoft» (`Envio_Derecho_Conversion_Luxoft`), programado una sola vez y **sin activar** (borrador). Inicio provisional: 05/12/2026 a las 09:00 (hora de México); hay que confirmarlo en Flow Builder antes de activarlo.
  - Busca al usuario con el correo de Abraham para el nombre del saludo. En DEV y UAT no lo encuentra y el correo sale sin nombre.
  - Envía `Derecho_Conversion_Luxoft_ES` y luego `Derecho_Conversion_Luxoft_EN` con la acción «Enviar correo con plantilla» (`EnvioCorreoPlantilla`), desde info@avanzaseguro.com.
  - Cada correo lleva sus propias ligas de respuesta y crea su registro en «Respuestas a correos». La copia recibe el mismo correo, así que una respuesta de Abraham o de Sergio queda en el mismo registro.
  - **Cambio del 07/12/2026 (versión general):** en PROD alguien cambió el borrador para enviar a norma.herrera.lima@dxc.com con copia a abraham.gonzalez@avanzaseguro.com. El flujo toma esos destinatarios y ahora manda la versión general de las dos plantillas, para que Luxoft la reenvíe a sus empleados (ver «Liga general para correos que reenvía el cliente»).
    - La acción `EnvioCorreoPlantilla` tiene un dato nuevo, «Campaña de respuesta (liga general)» (`campana`). Con `Derecho_Conversion_Luxoft`, el correo va sin nombre y con los botones a la liga general, y no crea registro de respuesta. Cada empleado deja el suyo al confirmar.
    - Ya no busca al usuario del saludo (`Obtener_destinatario`). Sigue en borrador y con el inicio del 05/12/2026: hay que cambiar la fecha antes de activarlo.
    - **DEV** (`0AfVE00000QotYb0AJ`) **y UAT** (`0AfcU00000CaArZSAV`): 20 de 20 pruebas (`EnvioCorreoPlantillaTest` y `RespuestaCorreoControllerTest`). En UAT se probó la acción con los mismos datos, pero a abraham.gonzalez con copia a sergio.uribe: salieron los dos correos y no se creó ningún registro de respuesta.
    - **PROD:** desplegado junto con el cambio sin correo de confirmación (ver abajo). El flujo queda en borrador, versión 3.
- **Cambios en `EnvioCorreoPlantilla`:**
  - Campo nuevo «Copia (opcional)», con correos separados por coma.
  - Si la plantilla tiene `{{LINK_RESPUESTA_<OPCION>}}`, crea el registro de Respuesta a correo y llena las ligas, igual que `EnvioPlantillaClienteBatch`. Si el correo no sale, el registro se borra.
  - La misma dirección ya no se omite cuando en la misma transacción se le envía otra plantilla (antes solo se veía la dirección y el registro).
- **DEV** (`0AfVE00000Qn2kr0AB`) **y UAT** (`0AfcU00000CVZIlSAP`): desplegados la acción, su prueba y el flujo, con 9 de 9 pruebas. Ahí la prueba conserva `CollectionsTestDataFactory` en lugar de `DatosPruebaPolizas`, como ya la tenían.
- **PROD:** desplegado el 04/12/2026 (validación `0AfUn000001SNIrKAO`, Quick Deploy `0AfUn000001SNKTKA4`), con 9 de 9 pruebas. El flujo quedó sin activar (versión `301Un00000uDwCQIA0`). Antes, PROD tenía `EnvioCorreoPlantilla` y su prueba iguales a la rama; respaldo en `C:\Salesforce\Avanza\respaldos-prod\2026-12-04-antes-de-flujo-luxoft`.

## Liga general para correos que reenvía el cliente

Hecho el 07/12/2026. **Desplegado en DEV** (`0AfVE00000Qon0A0AR`) **y en UAT** (`0AfcU00000CZrtnSAD`), con 10 de 10 pruebas en cada uno, más dos ajustes de la página y del controlador desplegados después en los dos. **En PROD desde el 07/12/2026** (ver «PROD» al final de esta sección).

Cambió la logística: Luxoft reenvía el derecho de conversión a sus empleados, así que el correo ya no lleva una liga personal. Además, Luxoft no tiene pólizas en Salesforce, así que no hay lista de empleados contra la cual comparar.

- **Campaña de respuesta** (`Campana_Respuesta__mdt`, metadatos personalizados editables en PROD sin desplegar). Registro `Derecho_Conversion_Luxoft`: títulos «Derecho de conversión» / «Conversion right», cliente `Luxoft Mexico, S.A. de C.V.`, remitente info@avanzaseguro.com, sin dominios restringidos y con «Recibe respuestas» encendido. Si se apaga, la liga dice que ya no se reciben respuestas.
- **Liga general:** `https://…/empresas/RespuestaCorreo?c=Derecho_Conversion_Luxoft&o=Contratar` (o `Cancelar`; `&l=en` en inglés).
  - La página pide el correo y el nombre completo.
  - Crea un registro de Respuesta a correo por correo y campaña (`Plantilla__c` = campaña, ligado a la cuenta del cliente), o reutiliza el que ya existe.
  - A ese correo le manda la plantilla `Empresas/Confirmar_Respuesta_ES` o `_EN` con su liga personal. La respuesta solo queda al dar **Confirmar** desde esa liga, así que nadie puede responder por otro.
- **Historial:** anota cada «Pidió confirmar X desde la liga general (nombre)» y cada respuesta confirmada.
- **Campos nuevos:** «Nombre que escribió» (`Nombre_Indicado__c`) y «Último correo de confirmación» (`Fecha_Solicitud__c`).
- **Vistas:** nueva «Derecho de conversión Luxoft»; a las otras cuatro se les agregaron el nombre y el correo.
- **Frenos contra abusos:**
  - No reenvía la confirmación al mismo correo antes de 2 minutos.
  - Máximo 2,000 registros nuevos por campaña al día.
  - Hay un campo oculto que solo llenan los robots, y sus envíos no se guardan.
  - Dominios permitidos opcionales en la campaña, por ejemplo `luxoft.com`.
- **Plantilla para Luxoft:** la página interna `/apex/RespuestaCorreoPlantilla?p=Derecho_Conversion_Luxoft_ES&c=Derecho_Conversion_Luxoft` (o `_EN`) descarga el HTML listo para reenviar (`PlantillaRespuestaGeneral`): sin el nombre del asegurado («Hola:»), con los botones a la liga general y las imágenes públicas de esa org. **Hay que descargarlo en PROD**, porque las ligas e imágenes son de cada org. Asunto sugerido: «Conoce tu derecho de conversión» / «Learn about your conversion right».
- **Arreglo de la página:** el recuadro gris de «respuesta anterior» salía vacío. Ahora la página decide con `hayPrevia`, `hayNota` y `hayError` del controlador.
- **Probado en el sitio de UAT** como invitado: formulario → correo de confirmación → Confirmar → respuesta e historial guardados. Los registros de prueba se borraron.
- **DEV:** el correo de confirmación no sale porque el dominio de info@avanzaseguro.com no está verificado en ese sandbox («email address domain isn't verified»). Tampoco sale como administrador. En UAT sí sale.
- **Permisos:** `Respuestas_Correo` da lectura a los dos campos nuevos y acceso a `RespuestaCorreoPlantilla` y a su clase. El usuario invitado no necesita nada nuevo: usa la misma página y la misma clase.
- **PROD (07/12/2026):** validación `0AfUn000001SPm5KAG` y Quick Deploy `0AfUn000001SPnhKAG`, 24 componentes y 10 de 10 pruebas (`RespuestaCorreoControllerTest`). Los 15 componentes nuevos y lo que cambió: `RespuestaCorreoController` y su prueba, la página `RespuestaCorreo`, el formato, las cuatro vistas y el conjunto de permisos. Se desplegó con el paquete de esos 24 componentes, no con `release-prod.xml`.
  - **Antes:** PROD tenía esos componentes iguales a la versión previa de la rama. Solo difería el formato que Salesforce agrega al bajarlos: `viewAllFields` en el conjunto de permisos, y en el formato la etiqueta de sección y la sección de ligas personalizadas. Respaldo en `C:\Salesforce\Avanza\respaldos-prod\2026-12-07-antes-de-liga-general-luxoft`.
  - **Revisado:** `PlantillaRespuestaGeneral` arma las dos plantillas con los botones a `https://avanzaseguro.my.site.com/empresas/RespuestaCorreo?c=Derecho_Conversion_Luxoft&o=…` (`&l=en` en inglés), sin marcas pendientes, solo con el costo de $507.81 y con imágenes que abren sin sesión. La página abre como invitado en español y en inglés. info@avanzaseguro.com está permitida para todos los perfiles.
  - **Probado en PROD** el 07/12/2026 como invitado, con sergio.uribe@volestra.com y «Contratar»: formulario → correo de confirmación aceptado → Confirmar → respuesta, fecha e historial guardados, ligado a la cuenta de Luxoft. El registro de prueba se borró (papelera de reciclaje).
  - **Falta:** descargar las dos plantillas en PROD y mandárselas a Luxoft.
- **Cambio del 07/12/2026: sin correo de confirmación.** Se pidió que, al llenar el formulario, la respuesta quede registrada sin mandar otro correo.
  - `RespuestaCorreoController.solicitar` guarda la opción, la fecha de respuesta y una línea de historial («Contratar desde la liga general (nombre)»). Si el mismo correo responde otra vez, se queda la última respuesta y el historial guarda las dos.
  - Dos clics seguidos con la misma opción, en menos de 2 minutos, no repiten la línea del historial. El campo trampa contra robots y el máximo diario siguen igual.
  - Ya no se usan la plantilla `Confirmar_Respuesta_ES/EN` ni el campo «Último correo de confirmación» (`Fecha_Solicitud__c`); siguen en la org. La vista «Derecho de conversión Luxoft» ya no muestra esa columna.
  - Con esto, quien conozca el correo de otra persona podría responder por ella. Se aceptó a cambio de quitar el paso del correo.
  - **DEV** (`0AfVE00000Qotwn0AB`) **y UAT** (`0AfcU00000CaBNpSAN`): 20 de 20 pruebas. Probado en el sitio de UAT como invitado: «Contratar» y luego «Cancelar» (en inglés) con el mismo correo dejaron un solo registro, con la última respuesta y las dos líneas de historial. El registro de prueba se borró.
  - **PROD** (07/12/2026): validación `0AfUn000001SPpJKAW` y Quick Deploy `0AfUn000001SPqvKAG`, 6 componentes y 20 de 20 pruebas: `EnvioCorreoPlantilla`, `RespuestaCorreoController` y sus pruebas, el flujo y la vista. Antes, las clases de PROD eran iguales a la rama. Respaldo en `C:\Salesforce\Avanza\respaldos-prod\2026-12-07-antes-de-liga-sin-confirmacion`. Probado en el sitio de PROD como invitado: «Contratar» quedó registrado al enviar el formulario, sin correo, ligado a la cuenta de Luxoft. El registro de prueba se borró.
- **Envío al listado de titulares (07/12/2026).** Se recibió «LISTADO CORREOS TITULAR LX 2026.xlsx» (póliza GMG-19008): 478 filas, 6 vacías, 5 titulares sin correo y 467 correos únicos. Se manda **solo la plantilla en español**, en su versión general con la liga de `Derecho_Conversion_Luxoft`, desde info@avanzaseguro.com y sin copia.
  - Clase nueva `EnvioPlantillaListaBatch` (y su prueba): manda la plantilla a un listado en segundo plano, 10 correos por lote (límite de envíos por transacción), con `EnvioCorreoPlantilla`. Quita las direcciones vacías y las repetidas.
  - Al terminar deja una tarea con el resumen y avisa por correo a quien lo lanzó, igual que el envío desde Asegurados (`EnvioCorreosAseguradosBatch`). El resumen trae los totales, el motivo de cada correo que no salió, a quiénes se envió y una nota. En este envío, la nota es la lista de los titulares sin correo. En PROD la tarea queda en la cuenta «Luxoft Mexico, S.A. de C.V.», porque la póliza GMG-19008 no está en PROD.
  - El flujo «Envío derecho de conversión Luxoft» ya no hace falta para este envío y sigue en borrador.
  - **DEV y UAT:** 2 de 2 pruebas. Probado en UAT con un correo válido, el mismo correo en mayúsculas y uno inválido: salió 1 correo, el repetido no se envió y el inválido quedó en el detalle. La tarea con el resumen se creó en la cuenta de Luxoft y después se borró. No se revisó si llegó el correo de aviso.
  - **PROD (07/12/2026):** validación `0AfUn000001SQGjKAO` y Quick Deploy `0AfUn000001SQILKA4`, 2 clases nuevas y 2 de 2 pruebas (`EnvioPlantillaListaBatchTest`). Las clases no existían en PROD, así que no hubo respaldo. **El envío no se ha lanzado.** El script con los 467 correos está en `C:\Salesforce\Avanza\respaldos-prod\2026-12-07-envio-luxoft-titulares\envio-luxoft-prod.apex`, fuera del repositorio porque lleva datos personales. Para lanzarlo: `sf apex run --file <ese archivo> -o AvanzaPRD`.
  - **Aviso del resumen a correos indicados:** `conAviso(para, copia)` manda el resumen a esas direcciones desde el remitente del envío. Si no se indica, sigue llegando a quien lo lanzó. DEV `0AfVE00000Qp9Le0AJ` y UAT `0AfcU00000CaWVVSA3`, 2 de 2 pruebas; en UAT se probó con aviso a sergio.uribe@volestra.com. PROD: validación `0AfUn000001SQJxKAO` y Quick Deploy `0AfUn000001SQLZKA4`. Antes, PROD era igual al commit `edef7f38`; respaldo en `C:\Salesforce\Avanza\respaldos-prod\2026-12-07-antes-de-aviso-envio-lista`.
  - **Primer envío en PROD (07/12/2026, 16:58 hora de México):** solo a los primeros 5 titulares del listado (rebeca.cruzmercado, aleksandr.polunin, roberto.hernandez, fernando.lopez y ricardo.reynoso, @dxc.com). Proceso `707Un00002RtgVyIAJ`: 5 enviados y 0 sin enviar. La tarea con el resumen quedó en la cuenta de Luxoft, y el aviso se mandó a abraham.gonzalez@avanzaseguro.com con copia a sergio.uribe@volestra.com. **Faltan 462.** Su script, ya sin esos 5, es `envio-luxoft-prod-restantes.apex`, en la misma carpeta que el original. No hay que correr `envio-luxoft-prod.apex`, porque repetiría los 5.
  - **Envío de los 462 restantes en PROD (07/12/2026, 17:42 hora de México):** se usó `envio-luxoft-prod-restantes.apex`. Proceso `707Un00002RtZd0IAF`: 47 lotes, sin errores, 462 enviados y 0 sin enviar. La tarea con el resumen quedó en la cuenta de Luxoft, y el aviso se mandó a Abraham con copia a Sergio. **Con esto, los 467 titulares con correo ya recibieron la plantilla en español.** Los 5 titulares sin correo en el listado no la recibieron.

## Pago directo de GMM Foxconn: jubilados e hijos mayores (09/12/2026)

Plantilla «Pago directo GMM FOXCONN» (`Empresas/Pago_Directo_GMM_Foxconn`) para GMG-27888 y GMG-27889. Cada titular recibe lo que paga por su certificado y los datos de la transferencia. Está en DEV, UAT y PROD. **Todavía no se envía a nadie.**

- **Cómo se envía:** en la póliza, «Enviar correo» de los movimientos de asegurados. Al elegir la plantilla se pide «Pagar a más tardar». Solo aparece en las pólizas de la etiqueta personalizada `Polizas_Pago_Directo_GMM`, y nunca en el sitio de empresas.
- **De dónde salen los datos (`PagoGmmContributoria`):**
  - el monto es la suma de la prima del titular y sus dependientes vigentes;
  - el grupo es la categoría de la póliza («00 JUBILADOS» → «Jubilados»);
  - la CLABE es la misma para todos y está en la etiqueta personalizada `CLABE_Pago_Directo_GMM`. Si no tiene 18 dígitos, dígito de control correcto y banco STP (646), no se envía nada;
  - el concepto es póliza, certificado y apellido paterno («GMG27888 CERT 999 PEREZ»). El certificado va sin ceros a la izquierda y la referencia numérica es el certificado («999»).
- **Un correo por certificado**, aunque varios titulares compartan dirección. No marca «Enviado» ni concluye el movimiento, para que la bienvenida siga pendiente. Lo enviado queda en una tarea de la póliza.
- **DEV** (`0AfVE00000QsWWz0AN`) **y UAT** (`0AfcU00000CfD42SAF`): 7 componentes y 7 de 7 pruebas (`PagoGmmContributoriaTest` y `RenovacionGmmContributoriaTest`).
- **Datos que se crean a mano en cada organización (no son metadatos):** el archivo `Datos_facturacion_GMM_Foxconn` (el Excel), su liga pública de descarga y el documento de tipo liga `Correo_GMM_Liga_Formato_Facturacion` en Correos Avanza. Ya están en DEV, UAT y PROD (archivo `069Un00000i7pHOIAY`, documento `015Un00000B9xc1IAB`). Para cambiar el Excel se sube una nueva versión del mismo archivo y la liga sigue sirviendo.
- **PROD (09/12/2026):** validación `0AfUn000001SUU1KAO` y Quick Deploy `0AfUn000001SUVdKAO`, 7 componentes y 7 de 7 pruebas. Se desplegó con el paquete de esos componentes, no con `release-prod.xml`. Antes, PROD era igual al commit `6108e4c6`; respaldo en `C:\Salesforce\Avanza\respaldos-prod\2026-12-09-antes-de-pago-directo-gmm`.
- **Ajuste del 09/12/2026 (CLABE única, concepto con apellido, certificado sin ceros y referencia):** DEV `0AfVE00000QsXrF0AV` y UAT `0AfcU00000CfEjGSAV`, 7 de 7 pruebas. PROD: validación `0AfUn000001SUXFKA4` y Quick Deploy `0AfUn000001SUYrKAO`, 7 componentes y 7 de 7 pruebas. Respaldo en `C:\Salesforce\Avanza\respaldos-prod\2026-12-09-antes-de-ajuste-pago-directo`.
- **Datos inventados en las pruebas (09/12/2026):** `PagoGmmContributoriaTest`, `RenovacionGmmContributoriaTest` y los comentarios ya no usan datos de asegurados. DEV `0AfVE00000QsYXB0A3`, UAT `0AfcU00000CfHagSAF` y PROD (validación `0AfUn000001SUaTKAW`, Quick Deploy `0AfUn000001SUc5KAG`), 4 clases y 7 de 7 pruebas.
- **Correos de ejemplo (09/12/2026):** cinco desde PROD, ninguno a los asegurados: tres a direcciones internas de Avanza y Volestra, y dos (uno por póliza, con datos reales) a los contactos de FII con copia a Avanza.
- **Parentesco:** el catálogo de PROD no tiene «Conyugue» (DEV y UAT sí), y los cónyuges quedaron sin parentesco: 17 en estas dos pólizas. El 09/12/2026 se les puso «Mujer» (15) o «Marido» (2), que se muestran como «Cónyuge»; la lista está en `parentesco-17-conyuges.csv`, en ese mismo respaldo. A otros 911 dependientes de GMG-27887, GMG-27890 y GMG-27891 les sigue faltando el parentesco.

## Ventana «Adjuntar documentos de varios asegurados» más ancha (10/12/2026)

El motivo por el que un archivo no se asignaba («Coincide con varias personas», «No detectado») quedaba cortado a la derecha. Solo cambia el componente `movimientosColectivo`.

- **Ventana:** ancho grande (`slds-modal_large`) solo en esta; las demás no cambian. La tabla tiene columnas fijas y el texto baja de renglón.
- **Por revisar:** van en rojo los archivos sin persona, los que no se subieron y los de otra póliza. Arriba de la tabla se dice cuántos son, contando todas las páginas.
- **DEV** `0AfVE00000QtO2j0AF`, **UAT** `0AfcU00000CgOS1SAN` y **PROD** `0AfUn000001SVMrKAO`: 1 componente, sin clases de Apex, por lo que no lleva pruebas. Respaldo en `C:\Salesforce\Avanza\respaldos-prod\2026-12-10-antes-de-ventana-adjuntar-documentos`.

## Archivos de varios asegurados: se asignan por póliza y certificado (10/12/2026)

En «Adjuntar documentos» de una póliza, el archivo solo puede ser de la familia que tiene su certificado, y el nombre dice de qué integrante es. Solo cambia el componente `movimientosColectivo`.

- **No se asigna** si el certificado no está en la póliza (dice cuál tiene la persona, si la reconoce), si es de otra póliza, si el nombre no es de nadie de ese certificado o si hay dos titulares y no se sabe de quién es.
- **Sin certificado:** a la persona que aún no tiene se le asigna por nombre y toma el del archivo. Los archivos que no traen certificado se asignan por RFC o nombre. En la oportunidad no cambia.
- **Dados de baja:** sus archivos se les asignan aunque su familia siga vigente.
- **DEV** `0AfVE00000QtPIA0A3` y `0AfVE00000Qta3u0AB`; **UAT** `0AfcU00000CgN30SAF` y `0AfcU00000CgRmUSAV`. El segundo despliegue de cada uno agrega a los dados de baja.
- **PROD** `0AfUn000001SVujKAG` y `0AfUn000001SVwLKAW` (dados de baja).
- **Certificados corregidos en PROD (GMG-27890):** las altas de SOL-0004 tenían otro número en lugar del certificado de la aseguradora. Se corrigieron 23 asegurados y sus 23 movimientos con el listado del 09/12/2026 (0000160386 a 0000160405); una dependiente de SOL-0005 tomó el de su titular. La lista con el dato anterior (`certificados-23-asegurados.csv`) y el componente anterior están en el respaldo `C:\Salesforce\Avanza\respaldos-prod\2026-12-10-antes-de-certificados-y-asignacion`.
