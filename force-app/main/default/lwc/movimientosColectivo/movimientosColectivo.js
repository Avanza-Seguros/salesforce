/**
 * @creation date: 31/10/2026
 * @author: Sergio Uribe Toledo - Volestra
 * @description: Altas, bajas y cambios de asegurados de una póliza colectiva de personas.
 *               - En la póliza (endosos): lista de asegurados vigentes y dados de baja, baja con fecha y motivo, alta de
 *                 titulares o dependientes, cambio de datos y carga del endoso o censo de la aseguradora para compararlo.
 *               - En la oportunidad de renovación: llena el censo con los asegurados vigentes de la póliza anterior y
 *                 permite los mismos movimientos sobre el censo (la baja lo quita de la renovación con su motivo).
 *               Usa MovimientosColectivoController; el archivo se lee con c-censo-colectivo en modo "lector".
 */
import { LightningElement, api, track } from 'lwc';
import { NavigationMixin } from 'lightning/navigation';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import LightningConfirm from 'lightning/confirm';
import { sePuedeEliminar, eliminarRegistro, eliminarSolicitud } from 'c/eliminarMovimiento';
import { fechaVisible, tiempoEntre, moneda, descargarExcel, paginasPdf } from 'c/lectorArchivos';
import { primasPorEndoso, listadoMovimiento, datosDocumento } from 'c/clasificadorArchivos';
import getDatos from '@salesforce/apex/MovimientosColectivoController.getDatos';
import datosComponente from '@salesforce/apex/PortalPolizasPestanas.datosComponente';
import aplicar from '@salesforce/apex/MovimientosColectivoController.aplicar';
import compararArchivo from '@salesforce/apex/MovimientosColectivoController.compararArchivo';
import traerDePoliza from '@salesforce/apex/MovimientosColectivoController.traerDePoliza';
import archivosAsegurado from '@salesforce/apex/MovimientosColectivoController.archivosAsegurado';
import asignarArchivos from '@salesforce/apex/MovimientosColectivoController.asignarArchivos';
import eliminarArchivo from '@salesforce/apex/MovimientosColectivoController.eliminarArchivo';
import completarCertificados from '@salesforce/apex/MovimientosColectivoController.completarCertificados';
import guardarPrimas from '@salesforce/apex/MovimientosColectivoController.guardarPrimas';
import contenidoPdf from '@salesforce/apex/MovimientosColectivoController.contenidoPdf';
import subirArchivo from '@salesforce/apex/MovimientosColectivoController.subirArchivo';
import subirDocumentoBaja from '@salesforce/apex/MovimientosColectivoController.subirDocumentoBaja';
import getPlantillas from '@salesforce/apex/ParticipantesPolizaController.getPlantillas';
import cambiarSeguimiento from '@salesforce/apex/MovimientosColectivoController.cambiarSeguimiento';
import enviarCorreo from '@salesforce/apex/ParticipantesPolizaController.enviarCorreo';
import cupoCorreos from '@salesforce/apex/ParticipantesPolizaController.cupoCorreos';
import enviarCorreoEnSegundoPlano from '@salesforce/apex/ParticipantesPolizaController.enviarCorreoEnSegundoPlano';
import estadoEnvio from '@salesforce/apex/ParticipantesPolizaController.estadoEnvio';
import enviarRenovacionGmm from '@salesforce/apex/RenovacionGmmContributoria.enviar';
import enviarPagoGmm from '@salesforce/apex/PagoGmmContributoria.enviar';
import POLIZAS_PAGO_DIRECTO from '@salesforce/label/c.Polizas_Pago_Directo_GMM';
import { llamar, fijarPortal, descargarDocumento } from 'c/portalContexto';
import { aplicarEnLotes, avisoParcial } from 'c/aplicarEnLotes';
// En el sitio las llamadas pasan por PortalPolizasMovimientos (valida la póliza y al contratante).
const aplicarSitio = (p) => llamar('MovimientosColectivo.aplicar', p, aplicar);
const compararArchivoSitio = (p) => llamar('MovimientosColectivo.compararArchivo', p, compararArchivo);
const archivosAseguradoSitio = (p) => llamar('MovimientosColectivo.archivosAsegurado', p, archivosAsegurado);
const getPlantillasSitio = () => llamar('Participantes.getPlantillas', {}, getPlantillas);
const enviarCorreoSitio = (p) => llamar('Participantes.enviarCorreo', p, enviarCorreo);
const enviarRenovacionGmmSitio = (p) => llamar('RenovacionGmm.enviar', p, enviarRenovacionGmm);
// Plantilla de renovación de GMM contributorio: un correo por titular con su familia; pide fecha límite y derecho de póliza.
const PLANTILLA_RENOVACION_GMM = 'Renovacion_GMM_Contributoria';
// Plantilla de pago directo de GMM contributorio: un correo por titular con lo que paga su certificado; pide la fecha límite.
// Solo la envía el ejecutivo y solo en las pólizas de la etiqueta Polizas_Pago_Directo_GMM.
const PLANTILLA_PAGO_GMM = 'Pago_Directo_GMM_Foxconn';
// Plantilla automática: a cada asegurado la de su tipo de movimiento en el ramo de la póliza («<prefijo>_<ramo>», por
// ejemplo Bienvenida_GMM, Baja_GMM, Cambio_GMM). El servidor elige con la misma regla
// (ParticipantesPolizaController.plantillasAutomaticas).
const PLANTILLA_AUTOMATICA = 'auto';
const PREFIJO_PLANTILLA = { Alta: 'Bienvenida', Baja: 'Baja', Cambio: 'Cambio' };
const NOMBRE_TIPO = { Alta: ['alta', 'altas'], Baja: ['baja', 'bajas'], Cambio: ['cambio', 'cambios'] };
// Asegurados por llamada al enviar correo: menos si van con adjuntos (límite de memoria de Apex).
const LOTE_CORREO = 25;
const LOTE_CORREO_ADJUNTOS = 5;
// Envíos de más asegurados que esto se hacen en segundo plano (proceso por lotes en el servidor, como la consola de envíos
// masivos): siguen aunque se cierre la pantalla y al terminar queda el resumen en una tarea de la póliza.
const ENVIO_EN_SEGUNDO_PLANO = 100;
// «Enviar correo a pendientes» por lotes: con la opción marcada, cada envío va a esta cantidad y los demás siguen pendientes.
const LOTE_PENDIENTES = 100;
// Cada cuánto se revisa el avance del envío en segundo plano (ms).
const REVISAR_ENVIO = 5000;
// Tamaño máximo por archivo al subir en lote (el contenido viaja en base64 a Apex, que admite unos 4 MB por llamada).
const MAX_ARCHIVO_LOTE = 3 * 1024 * 1024;
// Adjuntar muchos archivos a la vez: renglones por página y cada cuánto se refresca la tabla (ms).
const FILAS_PAGINA_VARIOS = 50;
// Archivos por llamada al adjuntar (cada uno crea hasta dos enlaces y actualiza su versión).
const LOTE_ADJUNTAR = 50;
const REFRESCO_VARIOS = 400;
// Deja que la pantalla se pinte entre tandas de trabajo.
const respiro = () => new Promise((resolve) => {
    // eslint-disable-next-line @lwc/lwc/no-async-operation
    setTimeout(resolve, 0);
});

// Páginas que se leen de un PDF para reconocer a quién corresponde.
const MAX_PAGINAS_PDF = 40;

const POR_PAGINA = 50;
// Espera tras la última tecla antes de aplicar lo escrito en la ventana de correo (ms).
const ESPERA_ESCRITURA = 400;
// Orden de textos (nombres, certificados): una sola instancia; localeCompare con opciones es lento con miles de registros.
const COLLATOR = new Intl.Collator('es', { numeric: true, sensitivity: 'base' });
// Registro que aún no tiene número de certificado (lo pone la aseguradora).
const POR_ASIGNAR = 'POR ASIGNAR';
const PARENTESCOS = ['Cónyuge', 'Hijo(a)', 'Padre/Madre', 'Suegro(a)', 'Otro'];

// Datos del archivo que se muestran en las altas (solo las columnas que el archivo trae).
const dato = (a, k) => {
    const v = a.datos && a.datos[k] !== undefined && a.datos[k] !== null ? a.datos[k] : a[k];
    return v === undefined || v === null ? '' : String(v).trim();
};
const COLUMNAS_ALTA = [
    { key: 'categoria', label: 'Categoría', valor: (a) => dato(a, 'categoria') },
    { key: 'fechaNacimiento', label: 'Fecha de nacimiento', valor: (a) => (dato(a, 'fechaNacimiento') ? fechaVisible(dato(a, 'fechaNacimiento')) : '') },
    { key: 'edad', label: 'Edad', num: true, valor: (a) => dato(a, 'edad') },
    { key: 'sexo', label: 'Género', valor: (a) => dato(a, 'sexo') },
    { key: 'numEmpleado', label: 'Núm. empleado', valor: (a) => dato(a, 'numEmpleado') },
    { key: 'rfc', label: 'RFC', valor: (a) => dato(a, 'rfc').toUpperCase() },
    { key: 'email', label: 'Correo', valor: (a) => dato(a, 'email') },
    { key: 'telefono', label: 'Teléfono', valor: (a) => dato(a, 'telefono') },
    { key: 'prima', label: 'Prima', num: true, valor: (a) => (dato(a, 'prima') ? moneda(Number(dato(a, 'prima'))) : '') }
];

export default class MovimientosColectivo extends NavigationMixin(LightningElement) {
    // Ventana de archivos del asegurado.
    @track archivos = { id: null, nombre: '', destinoId: null, lista: [], cargando: false };
    @api readOnly = false;
    @track datos = null;
    @track revision = null;
    // Avance del envío en lotes («Aplicando lote 2 de 9…»).
    avance = '';
    // Envío de correos en segundo plano en curso ({ texto }).
    envioFondo = null;
    @track form = {};
    cargando = false;
    errorMensaje = '';
    vista = 'lista';
    // Filtro de la lista: en la póliza (Salesforce) abre en «Pendientes» (lo que falta por atender); en el sitio y en la
    // oportunidad, en los vigentes.
    filtroElegido = null;
    get filtroInicial() { return this.enPoliza && this.interno ? 'pendientes' : 'vigentes'; }
    get filtro() { return this.filtroElegido || this.filtroInicial; }
    busqueda = '';
    // Pólizas con miles de asegurados: lo que se calcula sobre todos (filtros, conteos, orden, pendientes de correo) se
    // guarda y solo se recalcula cuando cambian los datos, el filtro, la búsqueda o el orden, no en cada clic.
    _memo = {};
    memo(clave, deps, calcular) {
        const c = this._memo[clave];
        if (c && c.deps.length === deps.length && c.deps.every((d, i) => d === deps[i])) { return c.valor; }
        const valor = calcular();
        this._memo[clave] = { deps, valor };
        return valor;
    }
    // Texto de búsqueda de cada asegurado, ya sin acentos.
    textoBusqueda(m) {
        const textos = this.memo('textos', [this.datos], () => new Map());
        let t = textos.get(m);
        if (t === undefined) {
            t = this.fold(`${m.nombre} ${m.certificado || ''} ${m.titularNombre || ''} ${m.categoria || ''} ${m.correo || ''}`);
            textos.set(m, t);
        }
        return t;
    }
    busquedaHistorial = '';
    pagina = 1;
    modal = null;
    solicitudesExcel = [];
    seleccion = new Set();
    archivoNombre = '';
    // Fecha, endoso, motivo y comentario comunes de la revisión del archivo.
    @track comun = {};
    abierto = false;
    _recordId;
    // Sitio de empresas (portalPolizas): igual que en Salesforce; los datos vienen de PortalPolizasPestanas y las acciones
    // pasan por PortalPolizasMovimientos. No se muestran archivos, correos, Generar Excel ni enlaces a registros de Salesforce.
    @api portal = false;
    @api cuentaVistaPrevia;
    get interno() { return !this.portal; }
    // Sitio, contratante de una póliza empresarial: Nueva solicitud abre el formulario de solicitudes
    // (c-portal-solicitudes, lo muestra c-portal-polizas).
    get conFormulario() { return this.portal && this.puedeEditar && !!this.datos && this.datos.puedeSolicitar === true; }
    get conCarga() { return !this.conFormulario; }
    handleNuevaSolicitud() { this.pedir(null, []); }
    pedir(tipo, ids) { this.dispatchEvent(new CustomEvent('nuevasolicitud', { detail: { tipo, ids } })); }
    // En GMM no aplican los endosos (ni en Salesforce ni en el sitio).
    get esGmm() { return /^gmm/i.test((this.datos && this.datos.ramo) || ''); }
    get conEndosos() { return this.enPoliza && !this.esGmm; }
    // Número de endoso y datos del endoso (prima y documento) en los formularios.
    get pideEndoso() { return this.interno && !this.esGmm; }
    get correoPendientes() { return this.enPoliza && !this.portal; }
    // El seguimiento se cambia con un clic solo en Salesforce (en el sitio el cliente solo lo ve).
    // Folio de la aseguradora de cada movimiento: solo en Salesforce.
    get conFolioAseguradora() { return !this.portal; }
    get cambiaSeguimiento() { return this.enPoliza && !this.portal && this.puedeEditar; }
    // En el sitio de empresas se agrega «mov-portal» para tomar el estilo de Oportunidades.
    get claseRaiz() { return this.portal ? 'mov mov-portal' : 'mov'; }

    @api
    get recordId() { return this._recordId; }
    set recordId(v) {
        const cambio = v !== this._recordId;
        this._recordId = v;
        if (cambio) { this.volteadas = new Set(); }
        if (cambio && v) { this.cargar(); }
    }

    @api
    recargar() {
        return this.cargar();
    }

    async cargar() {
        if (!this._recordId) { return; }
        // Espera a que lleguen todas las propiedades (portal, cuentaVistaPrevia) antes de la primera carga.
        await Promise.resolve();
        if (this.portal) { fijarPortal(this._recordId, this.cuentaVistaPrevia); }
        this.cargando = true;
        try {
            this.datos = await (this.portal
                ? datosComponente({ policyId: this._recordId, cuentaVistaPrevia: this.cuentaVistaPrevia || null, tipo: 'asegurados' })
                : getDatos({ recordId: this._recordId }));
            this.seleccion = new Set();
            this.errorMensaje = '';
        } catch (e) {
            this.mostrarError(e);
        } finally {
            this.cargando = false;
        }
    }

    // ============================================================
    // Estado general
    // ============================================================
    get enPoliza() { return !!this.datos && this.datos.contexto === 'poliza'; }
    // Petición desde archivo en Salesforce (póliza): no se pide fecha, número de endoso ni comentario; cada movimiento
    // lleva la fecha y el endoso que trae el archivo (sin fecha, la de hoy).
    get pideDatosArchivo() { return !(this.interno && this.enPoliza); }
    get pideEndosoArchivo() { return this.pideEndoso && !this.enPoliza; }
    get enOportunidad() { return !!this.datos && this.datos.contexto === 'oportunidad'; }
    // Póliza individual: sin fecha de movimiento ni de cierre (solo las empresariales las muestran). El tipo sale de la
    // oportunidad de origen; si la póliza no viene de una, es individual cuando tiene un solo registro.
    get esIndividual() {
        if (!this.enPoliza) { return false; }
        const t = this.datos.tipoContratacion;
        if (t) { return t !== 'Colectiva'; }
        return this.memo('individual', [this.datos], () => (this.datos.miembros || []).filter((m) => m.esTitular).length <= 1);
    }
    get conFechasMovimiento() { return !this.esIndividual; }
    get conFechaCierre() { return this.enPoliza && !this.esIndividual; }
    // En la oportunidad solo aplica cuando el cliente ya tiene una póliza del ramo (renovación).
    get visible() { return !!this.datos && this.datos.aplica !== false && (this.enPoliza || (this.enOportunidad && !!this.datos.polizaAnteriorId)); }
    get noAplica() { return this.enPoliza && this.datos.aplica === false; }
    // Flotilla: los movimientos son de vehículos (c-movimientos-flotilla).
    get esFlotilla() { return this.noAplica && this.datos.flotilla === true; }
    // Daños / Empresarial: los movimientos son de ubicaciones (c-movimientos-ubicaciones).
    get esUbicaciones() { return this.noAplica && this.datos.ubicaciones === true; }
    get sinMovimientosBienes() { return this.noAplica && !this.esFlotilla && !this.esUbicaciones; }
    get puedeEditar() { return !this.readOnly && this.visible; }
    get titulo() { return this.enPoliza ? 'Asegurados de la póliza' : 'Renovación: altas, bajas y cambios'; }
    get subtitulo() {
        if (this.enPoliza) { return 'Endosos durante la vigencia: alta, baja (con motivo) y cambios de datos.'; }
        const fin = this.datos.polizaAnteriorFin ? ` (vence el ${fechaVisible(this.datos.polizaAnteriorFin)})` : '';
        return `Renueva la póliza ${this.datos.polizaAnteriorNombre}${fin}. Ajusta aquí el censo de la nueva vigencia.`;
    }
    // En la oportunidad el panel se abre y cierra para no ocupar espacio en la pantalla de la oportunidad.
    get mostrarCuerpo() { return this.enPoliza || this.abierto; }
    get textoAbrir() { return this.abierto ? 'Ocultar' : 'Abrir'; }
    toggleAbierto() { this.abierto = !this.abierto; }

    get enLista() { return this.vista === 'lista'; }
    get enArchivo() { return this.vista === 'archivo'; }
    get enRevision() { return this.vista === 'revision'; }
    get enHistorial() { return this.vista === 'historial'; }
    get enEndosos() { return this.vista === 'endosos'; }
    verLista() { this.vista = 'lista'; this.revision = null; }
    verHistorial() { this.vista = 'historial'; }
    verEndosos() { this.vista = 'endosos'; }

    // PDF de endosos sin asegurados (Vida o GMM): se abre «Registrar endoso» con sus datos, uno tras otro.
    handleEndosoLeido(e) {
        this._endososPendientes = (e.detail && e.detail.endosos) || [];
        this.vista = 'endosos';
    }
    renderedCallback() {
        if (!this._endososPendientes || !this._endososPendientes.length || this.vista !== 'endosos') { return; }
        const c = this.template.querySelector('c-endosos-poliza');
        if (!c) { return; }
        const lista = this._endososPendientes;
        this._endososPendientes = null;
        c.registrarLeidos(lista);
    }
    verArchivo() { this.vista = 'archivo'; this.revision = null; }

    get miembros() { return (this.datos && this.datos.miembros) || []; }
    get vigentes() { return this.memo('vigentes', [this.datos], () => this.miembros.filter((m) => m.activo)); }
    get totalVigentes() { return this.vigentes.length; }
    get totalTitulares() { return this.memo('titulares', [this.datos], () => this.vigentes.filter((m) => m.esTitular).length); }
    get totalDependientes() { return this.totalVigentes - this.totalTitulares; }
    get totalBajas() { return this.miembros.length - this.totalVigentes; }
    get totalMovimientos() { return ((this.datos && this.datos.movimientos) || []).length; }
    get textoHistorial() { return `Historial (${this.totalMovimientos})`; }
    get sinAsegurados() { return this.miembros.length === 0; }
    // Los documentos se reconocen para titulares y dependientes; los de un dependiente quedan también en su titular (a él
    // se le envía el correo).
    get personasArchivo() { return this.miembros; }
    get sinPersonas() { return this.miembros.length === 0; }
    familiaDe(m) { return m.esTitular ? m.id : (m.titularId || m.id); }
    // La persona con más puntos; si empatan las de una misma familia (p. ej. por el certificado), su titular.
    mejorPersona(hallados) {
        if (!hallados.length) { return { mejor: null, empate: false }; }
        const max = Math.max(...hallados.map((h) => h.puntos));
        const arriba = hallados.filter((h) => h.puntos === max);
        if (arriba.length === 1) { return { mejor: arriba[0], empate: false }; }
        const titular = arriba.find((h) => h.m.esTitular) || null;
        return titular && arriba.every((h) => this.familiaDe(h.m) === titular.m.id) ? { mejor: titular, empate: false } : { mejor: null, empate: true };
    }
    get puedeTraer() { return this.puedeEditar && this.enOportunidad && this.datos.aseguradosAnterior > 0; }
    get textoTraer() { return `Traer ${this.datos.aseguradosAnterior} asegurados vigentes de ${this.datos.polizaAnteriorNombre}`; }

    // ============================================================
    // Lista
    // ============================================================
    get opcionesFiltro() {
        const n = this.memo('conteos', [this.datos], () => ({
            cambios: this.miembros.filter((m) => m.tipoMovimiento === 'Cambio').length,
            sinCorreo: this.miembros.filter((m) => this.sinEnviar(m)).length,
            conCorreo: this.miembros.filter((m) => m.correoEnviado).length
        }));
        return [
            this.interno ? { label: `Pendientes (${this.totalPendientes})`, value: 'pendientes' } : { label: `Vigentes (${this.totalVigentes})`, value: 'vigentes' },
            { label: `Dados de baja (${this.totalBajas})`, value: 'bajas' },
            { label: `Cambios (${n.cambios})`, value: 'cambios' },
            { label: `Correo sin enviar (${n.sinCorreo})`, value: 'sincorreo' },
            { label: `Correo enviado (${n.conCorreo})`, value: 'concorreo' },
            { label: `Todos (${this.miembros.length})`, value: 'todos' }
        ];
    }
    handleFiltro(e) { this.filtroElegido = e.detail.value; this.pagina = 1; }
    // Movimiento por atender: Solicitado o En proceso, de una solicitud que tampoco está concluida ni rechazada.
    esPendiente(x, info) {
        const s = info.get(x.solicitud);
        if (s && s.seguimiento !== 'Solicitado' && s.seguimiento !== 'En proceso') { return false; }
        const seg = this.seguimientoDe(x, info);
        // El estatus de la solicitud es manual: sigue pendiente aunque todos sus registros estén concluidos.
        return seg === 'Solicitado' || seg === 'En proceso' || (this.agrupado && !!s && !s.abiertos);
    }
    tienePendiente(x, info) { return this.esPendiente(x, info) || (x.movimientos || []).some((y) => this.esPendiente(y, info)); }
    // Pendientes como se ven en la tabla: solicitudes (agrupada) o registros.
    get totalPendientes() {
        return this.memo('totalPendientes', [this.datos, this.agrupado], () => this.calcularPendientes());
    }
    calcularPendientes() {
        const info = this.infoSolicitudes;
        if (!this.agrupado) { return this.miembros.filter((x) => this.tienePendiente(x, info)).length; }
        const folios = new Set(this.solicitudes.filter((x) => x.portal && !x.total && (x.seguimiento === 'Solicitado' || x.seguimiento === 'En proceso')).map((x) => x.folio));
        this.miembros.forEach((x) => {
            const movs = (x.movimientos || []).filter((y) => info.has(y.solicitud));
            (movs.length ? movs : [x]).filter((y) => this.esPendiente(y, info)).forEach((y) => folios.add(movs.length ? y.solicitud : ''));
        });
        return folios.size;
    }
    get sinResultados() { return this.agrupado ? !this.filtradosAgrupados.length : !this.filtrados.length; }
    get textoSinResultados() {
        return this.filtro === 'pendientes' && !this.fold(this.busqueda).trim() ? 'No hay movimientos pendientes por atender.'
            : 'No hay registros con este filtro.' + (this.filtro === 'todos' ? '' : ' Elige «Todos» para buscar en toda la póliza.');
    }
    // La búsqueda se aplica cuando se deja de escribir (no con cada letra).
    handleBusqueda(e) {
        const valor = e.target.value || '';
        clearTimeout(this._busquedaTimer);
        // eslint-disable-next-line @lwc/lwc/no-async-operation
        this._busquedaTimer = setTimeout(() => this.aplicarBusqueda(valor), 300);
    }
    aplicarBusqueda(valor) {
        const antes = !!this.fold(this.busqueda).trim();
        this.busqueda = valor;
        if (antes !== !!this.fold(this.busqueda).trim()) { this.volteadas = new Set(); }
        this.pagina = 1;
    }

    // ============================================================
    // Orden por columna (clic en el título)
    // ============================================================
    orden = { campo: null, asc: true };
    ordenar(e) {
        const campo = e.currentTarget.dataset.campo;
        this.orden = this.orden.campo === campo ? { campo, asc: !this.orden.asc } : { campo, asc: true };
        this.pagina = 1;
    }
    get flechas() {
        const f = {};
        ['certificado', 'nombre', 'parentesco', 'sexo', 'categoria', 'nacimiento', 'alta', 'movimiento', 'creacion', 'cierre', 'prima',
            'estado', 'seguimiento', 'envio', 'correo'].forEach((c) => { f[c] = this.orden.campo === c ? (this.orden.asc ? '▲' : '▼') : ''; });
        return f;
    }
    // Encabezados de la tabla de asegurados: arriba de la tabla sin agrupar y, agrupada, dentro de cada solicitud
    // desplegada (arriba de sus registros).
    get columnasDetalle() {
        const f = this.flechas;
        const col = (campo, label, clase = 'col-orden') => ({ key: campo, campo, label, clase, flecha: f[campo] });
        const l = [col('certificado', 'Certificado'), col('nombre', 'Nombre'), col('parentesco', 'Parentesco'), col('sexo', 'Sexo'), col('categoria', 'Categoría'),
            col('nacimiento', 'Fecha de nacimiento'), col('alta', 'Fecha de alta')];
        if (this.conFechasMovimiento) { l.push(col('movimiento', 'Fecha de movimiento')); }
        if (this.enPoliza) { l.push(col('creacion', 'Fecha de creación')); }
        if (this.conFechaCierre) { l.push(col('cierre', 'Fecha de cierre')); }
        l.push(col('prima', 'Prima', 'num col-orden'), col('estado', 'Estado'));
        if (this.enPoliza) { l.push(col('seguimiento', 'Seguimiento'), col('envio', 'Envío de correo'), col('correo', 'Correo')); }
        return l;
    }
    valorOrden(m, campo) {
        switch (campo) {
            case 'certificado': return m.certificado;
            case 'nombre': return m.nombre;
            case 'parentesco': return m.parentesco;
            case 'sexo': return this.sexoExcel(m);
            case 'categoria': return m.categoria;
            case 'nacimiento': return m.fechaNacimiento;
            case 'alta': return m.fechaAlta;
            case 'movimiento': return m.fechaMovimiento;
            case 'creacion': return m.fechaCreacion;
            case 'cierre': return m.fechaCierre;
            case 'prima': return this.primaDe(m);
            case 'estado': return m.tipoMovimiento || (m.activo ? 'Alta' : 'Baja');
            case 'seguimiento': return this.seguimientoDe(m);
            // Sin correo, pendiente y enviado (por fecha de envío).
            case 'envio': return m.correoEnviado ? `2${m.fechaCorreo || ''}` : (this.correoDe(m) ? '1' : '0');
            case 'correo': return this.correoDe(m);
            default: return null;
        }
    }
    comparar(a, b) {
        const { campo, asc } = this.orden;
        const va = this.valorOrden(a, campo);
        const vb = this.valorOrden(b, campo);
        const vacioA = va === null || va === undefined || va === '';
        const vacioB = vb === null || vb === undefined || vb === '';
        // Los vacíos siempre al final.
        if (vacioA || vacioB) { return vacioA === vacioB ? 0 : (vacioA ? 1 : -1); }
        const r = typeof va === 'number' && typeof vb === 'number'
            ? va - vb
            : COLLATOR.compare(String(va), String(vb));
        return asc ? r : -r;
    }
    // Las familias no se separan: el titular decide la posición y sus dependientes se ordenan debajo de él.
    ordenarLista(lista) {
        if (!this.orden.campo) { return lista; }
        const ids = new Set(lista.map((m) => m.id));
        const grupos = new Map();
        lista.forEach((m) => {
            const k = !m.esTitular && m.titularId && ids.has(m.titularId) ? m.titularId : m.id;
            if (!grupos.has(k)) { grupos.set(k, { cabezas: [], deps: [] }); }
            const g = grupos.get(k);
            if (k === m.id) { g.cabezas.push(m); } else { g.deps.push(m); }
        });
        return [...grupos.values()]
            .sort((g1, g2) => this.comparar(g1.cabezas[0], g2.cabezas[0]))
            .flatMap((g) => [...g.cabezas, ...g.deps.sort((d1, d2) => this.comparar(d1, d2))]);
    }

    get filtrados() {
        const sinOrden = this.filtradosSinOrden;
        return this.memo('filtrados', [sinOrden, this.orden], () => this.ordenarLista(sinOrden));
    }
    get filtradosSinOrden() {
        return this.memo('filtradosSinOrden', [this.datos, this.filtro, this.busqueda], () => this.calcularFiltrados());
    }
    calcularFiltrados() {
        const q = this.fold(this.busqueda);
        const pendientes = this.filtro === 'pendientes';
        const info = pendientes ? this.infoSolicitudes : null;
        return this.miembros.filter((m) => {
            if (pendientes && !this.tienePendiente(m, info)) { return false; }
            if (this.filtro === 'vigentes' && !m.activo) { return false; }
            if (this.filtro === 'bajas' && m.activo) { return false; }
            if (this.filtro === 'cambios' && m.tipoMovimiento !== 'Cambio') { return false; }
            if (this.filtro === 'sincorreo' && !this.sinEnviar(m)) { return false; }
            if (this.filtro === 'concorreo' && !m.correoEnviado) { return false; }
            if (!q) { return true; }
            return this.textoBusqueda(m).includes(q);
        });
    }
    // ============================================================
    // Solicitudes del cliente: cada registro de movimientos (un archivo, una baja, un alta o un cambio) queda en una
    // solicitud con folio (SOL-0001...). La tabla se agrupa por solicitud, con todos los movimientos de cada asegurado.
    // ============================================================
    agruparSolicitud = true;
    // Solicitud del sitio que el ejecutivo está atendiendo: los movimientos que registre llevan su folio.
    handleCambioSeguimiento() { this.cargar(); }
    // ===== Eliminar (solo en Salesforce): un registro o toda la solicitud =====
    async handleEliminarRegistro(e) {
        const id = e.currentTarget.dataset.mov;
        const r = this.miembros.flatMap((x) => [x, ...this.movimientosDe(x)]).find((x) => x.movimientoId === id);
        if (!r) { return; }
        await this.eliminar(() => eliminarRegistro({ policyId: this._recordId, folio: r.solicitud, movimientoId: id, tipo: r.tipoMovimiento,
            nombre: r.nombre || 'el registro',
            conDependientes: r.esTitular && this.registrosDe(r.solicitud).some((x) => x.titularId === r.id && x.tipoMovimiento === r.tipoMovimiento) }));
    }
    async handleEliminarSolicitud(e) {
        const { folio } = e.currentTarget.dataset;
        await this.eliminar(() => eliminarSolicitud({ policyId: this._recordId, folio, registros: this.registrosDe(folio) }));
    }
    async eliminar(accion) {
        try {
            const hecho = await accion();
            if (!hecho) { return; }
            this.toast('Eliminar', hecho, 'success');
            await this.cargar();
            this.avisarCambio();
        } catch (err) {
            this.mostrarError(err);
        }
    }
    // Concluir la solicitud funciona como «Enviar correo a pendientes» para ella: se eligen la plantilla y los adjuntos y, al
    // enviar, queda concluida (los que no tienen correo o ya lo recibieron solo se concluyen).
    concluyeFolio = '';
    // Registro que se concluye (null: toda la solicitud): funciona igual, solo con su correo.
    concluyeRegistro = null;
    get concluye() { return !!this.concluyeFolio || !!this.concluyeRegistro; }
    // El registro con correo por enviar: solo el último movimiento del asegurado (el correo es de ese).
    pendienteDe(movimientoId) { return movimientoId ? this.indicePendientes.porMovimiento.get(movimientoId) || null : null; }
    pendientesDe(folio) { return folio ? this.indicePendientes.porFolio.get(folio) || [] : []; }
    // Pendientes de correo por movimiento y por solicitud (cada renglón y cada solicitud los consulta).
    get indicePendientes() {
        return this.memo('indicePendientes', [this.datos], () => {
            const porMovimiento = new Map();
            const porFolio = new Map();
            this.pendientesCorreo.forEach((m) => {
                if (m.movimientoId && !porMovimiento.has(m.movimientoId)) { porMovimiento.set(m.movimientoId, m); }
                if (m.solicitud) {
                    if (!porFolio.has(m.solicitud)) { porFolio.set(m.solicitud, []); }
                    porFolio.get(m.solicitud).push(m);
                }
            });
            return { porMovimiento, porFolio };
        });
    }
    handleConcluir(e) {
        const { folio, movimientoId } = e.detail;
        if (movimientoId) {
            const m = this.pendienteDe(movimientoId);
            if (!m) { return; }
            this.solicitudesCorreo = [];
            this.concluyeFolio = '';
            this.concluyeRegistro = { folio, movimientoId, nombre: m.nombre };
            this.abrirCorreo([m.id], false);
            return;
        }
        const ids = this.pendientesDe(folio).map((m) => m.id);
        if (!ids.length) { return; }
        this.solicitudesCorreo = [];
        this.concluyeFolio = folio;
        this.concluyeRegistro = null;
        this.abrirCorreo(ids, false);
    }
    get tituloCorreoModal() {
        if (this.concluyeRegistro) { return `Concluir a ${this.concluyeRegistro.nombre}`; }
        return this.concluyeFolio ? `Concluir el movimiento ${this.concluyeFolio.replace(/^SOL-/i, '')}` : 'Enviar correo';
    }
    get textoConcluir() {
        if (this.concluyeRegistro) { return 'Al enviar, el registro queda Concluido. Si era el último abierto de su movimiento, el movimiento también queda Concluido y se manda el resumen al cliente.'; }
        return 'Al enviar, el movimiento y sus registros quedan Concluidos y se manda el resumen al cliente. Los registros sin correo, o que ya lo recibieron, solo se concluyen.';
    }
    concluirSinCorreo() { return this.concluirSolicitud(); }
    async concluirSolicitud() {
        const reg = this.concluyeRegistro;
        const folio = reg ? reg.folio : this.concluyeFolio;
        this.correo = { ...this.correo, enviando: true, avance: reg ? 'Concluyendo el registro…' : 'Concluyendo el movimiento…' };
        try {
            const aviso = await cambiarSeguimiento({ policyId: this._recordId, folio: folio || null, movimientoId: reg ? reg.movimientoId : null,
                valor: 'Concluido', motivo: null });
            this.toast('Seguimiento', `${reg ? reg.nombre : 'El movimiento ' + folio.replace(/^SOL-/i, '')} quedó Concluido.${aviso ? ' ' + aviso : ''}`, 'success');
            this.concluyeFolio = '';
            this.concluyeRegistro = null;
            this.modal = null;
            await this.cargar();
        } catch (err) {
            this.correo = { ...this.correo, errores: [this.textoError(err)] };
        } finally {
            this.correo = { ...this.correo, enviando: false, avance: '' };
        }
    }
    // Las solicitudes salen sin desplegar; al buscar se despliegan para ver los resultados. Aquí van las que el usuario
    // cambió (desplegó o, al buscar, ocultó).
    volteadas = new Set();
    estaColapsada(folio) { return this.volteadas.has(folio) === !!this.fold(this.busqueda).trim(); }
    get solicitudes() { return (this.datos && this.datos.solicitudes) || []; }
    get infoSolicitudes() { return this.memo('infoSolicitudes', [this.datos], () => new Map(this.solicitudes.map((x) => [x.folio, x]))); }
    // Seguimiento del trámite del registro: Concluido al cerrarse su movimiento; si no, el que se le eligió a mano o el de
    // su solicitud (Solicitado o En proceso). Sin movimiento registrado, nada.
    seguimientoDe(m, info) {
        if (!m.fechaCreacion) { return ''; }
        if (m.seguimientoMov === 'Rechazado') { return 'Rechazado'; }
        if (m.fechaCierre) { return 'Concluido'; }
        if (m.seguimientoMov) { return m.seguimientoMov; }
        const s = (info || this.infoSolicitudes).get(m.solicitud);
        return s && s.seguimiento === 'Solicitado' ? 'Solicitado' : 'En proceso';
    }
    claseSeguimiento(v) {
        return `estado seg-${{ Solicitado: 'solicitado', 'En proceso': 'proceso', Concluido: 'concluido', Rechazado: 'rechazada', Rechazada: 'rechazada' }[v] || 'sin'}`;
    }
    get hayAgrupacion() { return this.enPoliza && this.solicitudes.length > 0; }
    get agrupado() { return this.hayAgrupacion && this.agruparSolicitud; }
    toggleAgrupar(e) { this.agruparSolicitud = e.target.checked; this.pagina = 1; }
    toggleSolicitud(e) {
        const k = e.currentTarget.dataset.folio || '';
        const c = new Set(this.volteadas);
        if (c.has(k)) { c.delete(k); } else { c.add(k); }
        this.volteadas = c;
        if (this.pagina > this.paginas) { this.pagina = this.paginas; }
    }
    // Opciones al registrar: una solicitud nueva o una reciente de la póliza (para agregarle movimientos).
    get opcionesSolicitud() {
        // Sin las rechazadas; las del sitio que siguen por atender van primero.
        const lista = this.solicitudes.filter((x) => x.estadoPortal !== 'Rechazada');
        const orden = [...lista.filter((x) => x.pendiente), ...lista.filter((x) => !x.pendiente).slice(0, 20)];
        return [{ label: 'Nueva solicitud', value: 'nueva' }].concat(orden.map((x) => ({
            label: x.pendiente ? `${x.folio} · del sitio · caso ${x.caso}` : `${x.folio} · ${this.fechaHora(x.fecha)} · ${x.total} mov.${x.abiertos ? '' : ' · cerrada'}`,
            value: x.folio
        })));
    }
    // Asegurados por solicitud (la más reciente primero; sin solicitud al final) y, dentro, por la columna elegida.
    // Un renglón por cada movimiento del registro que tiene solicitud: la solicitud muestra todo lo que se pidió en ella
    // (altas, bajas y cambios) aunque el registro tenga después otro movimiento.
    movimientosDe(m) {
        return (m.movimientos || []).map((x) => ({ ...m, ...x, esMovimiento: true, filaKey: `${m.id}-${x.movimientoId}`,
            motivoBaja: x.tipoMovimiento === 'Baja' ? m.motivoBaja : null }));
    }
    // Filtro de la tabla para los movimientos de una solicitud («Vigentes» no oculta sus bajas).
    pasaMovimiento(m, info) {
        if (this.filtro === 'pendientes') { return this.esPendiente(m, info); }
        if (this.filtro === 'bajas') { return m.tipoMovimiento === 'Baja'; }
        if (this.filtro === 'cambios') { return m.tipoMovimiento === 'Cambio'; }
        if (this.filtro === 'sincorreo') { return this.sinEnviar(m); }
        if (this.filtro === 'concorreo') { return !!m.correoEnviado; }
        return true;
    }
    // Registros de una solicitud (o, sin folio, los que no tienen) para el Excel.
    registrosDe(folio) {
        const folios = this.infoSolicitudes;
        return this.miembros.flatMap((m) => {
            const movs = this.movimientosDe(m).filter((x) => folios.has(x.solicitud));
            return folio ? movs.filter((x) => x.solicitud === folio) : (movs.length ? [] : [m]);
        });
    }
    // Solicitud del sitio que aún no tiene registros (sin buscar ni filtrar): también sale, para poder atenderla.
    vacia(s) {
        return !!s && s.portal && !s.total && !this.fold(this.busqueda).trim() && this.filtro === this.filtroInicial
            && (s.seguimiento === 'Solicitado' || s.seguimiento === 'En proceso' || (this.portal && s.seguimiento === 'Rechazada'));
    }
    get filtradosAgrupados() {
        return this.memo('filtradosAgrupados', [this.datos, this.filtro, this.busqueda, this.orden], () => this.calcularAgrupados());
    }
    calcularAgrupados() {
        const infoVacias = this.infoSolicitudes;
        const porFolio = new Map(this.solicitudes.map((x) => [x.folio, []]));
        porFolio.set('', []);
        const q = this.fold(this.busqueda);
        const sinSolicitud = new Set(this.filtradosSinOrden.map((m) => m.id));
        this.miembros.forEach((m) => {
            const movs = this.movimientosDe(m).filter((x) => porFolio.has(x.solicitud));
            if (!movs.length) {
                if (sinSolicitud.has(m.id)) { porFolio.get('').push(m); }
                return;
            }
            if (q && !this.textoBusqueda(m).includes(q)) { return; }
            movs.filter((x) => this.pasaMovimiento(x, infoVacias)).forEach((x) => porFolio.get(x.solicitud).push(x));
        });
        return [...porFolio.entries()].filter(([k, l]) => l.length || this.vacia(infoVacias.get(k))).map(([k, l]) => ({ folio: k, lista: this.ordenarLista(l) }));
    }
    // Página actual en bloques: encabezado de la solicitud y sus asegurados (una solicitud colapsada solo muestra el
    // encabezado). Sin agrupar, un solo bloque sin encabezado.
    // Filas de la página: solo se vuelven a armar si cambia lo que se ve (datos, filtro, búsqueda, orden, página, agrupación,
    // solicitudes ocultas o selección). Así, escribir en una ventana no vuelve a dibujar la tabla de atrás.
    get bloques() {
        return this.memo('bloques', [this.datos, this.filtro, this.busqueda, this.orden, this.pagina, this.agrupado, this.volteadas,
            this.seleccion, this.readOnly, this.portal], () => this.calcularBloques());
    }
    calcularBloques() {
        const ini = (this.pagina - 1) * POR_PAGINA;
        const fin = ini + POR_PAGINA;
        if (!this.agrupado) {
            return [{ key: 'todos', encabezado: false, filas: this.filtrados.slice(ini, fin).map((m) => this.decorar(m)) }];
        }
        const info = this.infoSolicitudes;
        const paginas = this.paginas;
        const res = [];
        let n = 0;
        this.filtradosAgrupados.forEach((g) => {
            const colapsada = this.estaColapsada(g.folio);
            const filas = colapsada ? [] : g.lista;
            const visibles = filas.filter((x, i) => n + i >= ini && n + i < fin);
            // Colapsada: el encabezado va en la página donde le toca.
            const pagEnc = Math.min(Math.floor(n / POR_PAGINA) + 1, paginas);
            if (visibles.length || ((colapsada || !filas.length) && pagEnc === this.pagina)) {
                res.push(this.encabezadoSolicitud(g, info.get(g.folio), colapsada, visibles.map((m) => this.decorar(m, info, g.lista)), n < ini && !colapsada));
            }
            n += filas.length;
        });
        return res;
    }
    encabezadoSolicitud(g, s, colapsada, filas, continua) {
        const cuenta = { Alta: 0, Baja: 0, Cambio: 0 };
        g.lista.forEach((m) => {
            const t = m.tipoMovimiento || (m.activo ? 'Alta' : 'Baja');
            cuenta[t] = (cuenta[t] || 0) + 1;
        });
        const partes = [];
        if (cuenta.Alta) { partes.push(`${cuenta.Alta} ${cuenta.Alta === 1 ? 'alta' : 'altas'}`); }
        if (cuenta.Baja) { partes.push(`${cuenta.Baja} ${cuenta.Baja === 1 ? 'baja' : 'bajas'}`); }
        if (cuenta.Cambio) { partes.push(`${cuenta.Cambio} ${cuenta.Cambio === 1 ? 'cambio' : 'cambios'}`); }
        const endosos = [...new Set(g.lista.map((m) => m.numeroEndoso).filter((x) => x))];
        const abiertos = g.lista.filter((m) => m.fechaCreacion && !m.fechaCierre).length;
        const sin = !g.folio;
        // Fecha de apertura (la de la solicitud), fecha de cierre (cuando ya no tiene movimientos abiertos) y seguimiento.
        const creaciones = g.lista.map((m) => m.fechaCreacion).filter((x) => x).sort();
        const cierres = g.lista.map((m) => m.fechaCierre).filter((x) => x).sort();
        const apertura = s && s.fecha ? s.fecha : creaciones[0];
        const cierre = s ? s.cierre : (!abiertos && cierres.length ? cierres[cierres.length - 1] : null);
        const seguimiento = s && s.seguimiento ? s.seguimiento : (abiertos ? 'En proceso' : (creaciones.length ? 'Concluido' : ''));
        return {
            key: 'sol-' + (g.folio || 'sin'),
            encabezado: true,
            folio: g.folio,
            // Número de movimiento solo numérico (SOL-0004 → 0004); los registros sin solicitud son la carga inicial.
            titulo: sin ? 'Carga inicial' : String(g.folio).replace(/^SOL-/i, ''),
            poliza: (this.datos && this.datos.nombre) || '',
            aperturaTxt: this.fechaHora(apertura) || '—',
            cierreTxt: this.fechaHora(cierre) || '—',
            // Cuánto tardó en concluirse: de la apertura al cierre.
            respuestaTxt: tiempoEntre(apertura, cierre) || '—',
            seguimiento,
            claseSeguimiento: this.claseSeguimiento(seguimiento),
            // Prima del movimiento: la suma de lo que cobra la aseguradora por cada registro (o el total de sus endosos).
            primaTxt: s && s.prima !== null && s.prima !== undefined ? moneda(s.prima) : '—',
            // Encabezados de los registros, dentro de la solicitud desplegada.
            conEncabezadoDetalle: !colapsada && filas.length > 0,
            sub: sin ? 'Registrados antes de las solicitudes'
                : [s && s.fecha ? this.fechaHora(s.fecha) : '', s && s.portal ? `Del sitio · caso ${s.caso}${s.usuario ? ' · envió ' + s.usuario : ''}` : (s && s.usuario ? `Registró ${s.usuario}` : '')].filter((x) => x).join(' · '),
            resumen: g.lista.length ? `${g.lista.length} ${g.lista.length === 1 ? 'registro' : 'registros'}${partes.length ? ' · ' + partes.join(', ') : ''}`
                : 'Sin movimientos registrados',
            endososTxt: endosos.length ? `Endoso ${endosos.join(', ')}` : '',
            estadoTxt: sin ? '' : (abiertos ? `Abierta · ${abiertos} sin cerrar` : 'Cerrada'),
            claseEstado: `sol-estado ${abiertos ? 'sol-abierta' : 'sol-cerrada'}`,
            continua,
            icono: colapsada ? 'utility:chevronright' : 'utility:chevrondown',
            textoColapsar: colapsada ? 'Mostrar la solicitud' : 'Ocultar la solicitud',
            // Excel de la solicitud para la aseguradora: solo en Salesforce.
            folioExcel: this.portal || !g.lista.length ? null : g.folio,
            // Seguimiento de toda la solicitud (clic para cambiarlo) y el caso de la que envió el cliente.
            puedeSeguimiento: this.cambiaSeguimiento && !!s && !!seguimiento,
            sinMovimientos: !!s && !s.total,
            puedeEliminar: this.cambiaSeguimiento && !!s && sePuedeEliminar(g.folio, s.seguimiento),
            editaFolioAseguradora: this.cambiaSeguimiento && !!s && !!g.folio,
            folioAseguradora: (s && s.folioAseguradora) || '',
            folioAseguradoraTxt: (s && s.folioAseguradora) || '—',
            correosPendientes: this.cambiaSeguimiento ? this.pendientesDe(g.folio).length : 0,
            ligaCaso: !this.portal && s && s.casoId ? `/lightning/r/Case/${s.casoId}/view` : null,
            casoTxt: s && s.caso ? `Caso ${s.caso}` : '',
            // Respuesta del ejecutivo (motivo del rechazo): la ve el cliente en el sitio.
            respuesta: this.portal && s && s.respuesta ? s.respuesta : '',
            filas
        };
    }
    get columnasTabla() {
        return 11 + (this.conFechasMovimiento ? 1 : 0) + (this.enPoliza ? 4 : 0) + (this.conFechaCierre ? 1 : 0);
    }

    get filas() {
        return this.memo('filas', [this.datos, this.filtro, this.busqueda, this.orden, this.pagina, this.seleccion, this.readOnly, this.portal], () => {
            const ini = (this.pagina - 1) * POR_PAGINA;
            return this.filtrados.slice(ini, ini + POR_PAGINA).map((m) => this.decorar(m));
        });
    }
    // Prima del registro: lo que cobra la aseguradora por su movimiento; en una solicitud sin ese dato, la de la póliza.
    primaDe(x, grupo) {
        const tiene = (y) => y.primaMovimiento !== null && y.primaMovimiento !== undefined;
        if (tiene(x)) { return x.primaMovimiento; }
        return grupo && grupo.some(tiene) ? null : x.prima;
    }
    decorar(m, info, grupo) {
        const seguimiento = this.enPoliza ? this.seguimientoDe(m, info) : '';
        return ({
            ...m,
            filaKey: m.filaKey || m.id,
            certificadoTxt: m.certificado || (this.esIndividual ? '' : POR_ASIGNAR),
            seguimiento,
            claseSeguimiento: this.claseSeguimiento(seguimiento),
            // Clic para cambiar el estado del registro (en una solicitud rechazada se cambia el de la solicitud).
            puedeSeguimiento: this.cambiaSeguimiento && !!seguimiento && !!m.movimientoId
                && ((info || this.infoSolicitudes).get(m.solicitud) || {}).seguimiento !== 'Rechazada',
            // Al concluirlo se envía su correo, si aún no lo recibe.
            correosPendientes: this.cambiaSeguimiento && this.pendienteDe(m.movimientoId) ? 1 : 0,
            puedeEliminar: this.cambiaSeguimiento && !!m.movimientoId && sePuedeEliminar(m.solicitud, seguimiento),
            seleccionado: this.seleccion.has(m.id),
            // En el sitio las bajas se piden en Nueva solicitud: no se seleccionan registros.
            noSeleccionable: this.portal || !m.activo || !this.puedeEditar,
            claseFila: (m.esTitular ? '' : 'fila-dependiente') + ((m.esMovimiento ? m.tipoMovimiento !== 'Baja' : m.activo) ? '' : ' fila-baja'),
            sexoTxt: this.sexoExcel(m),
            nacimientoTxt: fechaVisible(m.fechaNacimiento),
            altaTxt: fechaVisible(m.fechaAlta),
            fechaMovimientoTxt: fechaVisible(m.fechaMovimiento),
            sumaTxt: moneda(m.sumaAsegurada),
            primaTxt: moneda(this.primaDe(m, grupo)),
            // Estado = último movimiento: Alta, Baja o Cambio.
            estado: m.tipoMovimiento || (m.activo ? 'Alta' : 'Baja'),
            conDetalleCambio: m.tipoMovimiento === 'Cambio' && !!m.detalleMovimiento,
            claseEstado: `estado estado-${String(m.tipoMovimiento || (m.activo ? 'Alta' : 'Baja')).toLowerCase()}`,
            puedeMover: m.activo && this.puedeEditar,
            textoArchivos: m.archivos ? `Archivos (${m.archivos})` : 'Adjuntar archivos',
            // Resaltado cuando ya tiene archivos.
            varianteArchivos: m.archivos ? 'brand' : 'border-filled',
            // Creación del movimiento y su cierre (al enviar el correo).
            fechaCreacionTxt: this.fechaHora(m.fechaCreacion),
            fechaCierreTxt: this.fechaHora(m.fechaCierre),
            // Correo: enviado (con fecha), pendiente o sin correo. Los dados de baja usan su correo personal.
            correoMostrar: this.correoDe(m),
            esCorreoPersonal: !m.activo && !!m.correoPersonal,
            esCorreoTitular: !m.activo && !m.correoPersonal && !m.esTitular && !!m.correoTitular,
            correoTxt: m.correoEnviado ? 'Enviado' : (this.correoDe(m) ? 'Pendiente' : 'Sin correo'),
            claseCorreo: `estado ${m.correoEnviado ? 'correo-enviado' : (this.correoDe(m) ? 'correo-pendiente' : 'correo-sin')}`,
            fechaCorreoTxt: m.correoEnviado ? this.fechaHora(m.fechaCorreo) : '',
            tituloCorreo: m.correoEnviado
                ? `Enviado el ${this.fechaHora(m.fechaCorreo)}${m.plantillaCorreo ? ' · ' + m.plantillaCorreo : ''}`
                : (this.correoDe(m) ? `Aún no se envía el correo a ${this.correoDe(m)}` : 'El asegurado no tiene correo'),
            puedeCorreo: this.enPoliza && (!!this.correoDe(m) || this.bajaPorEnviar(m)),
            // En el sitio no se adjuntan archivos ni se envían correos.
            // En el sitio, solo el contratante (quien puede editar) ve los archivos, si los hay; no adjunta.
            // Los dependientes, solo si ya tienen (p. ej. su carta de antigüedad).
            muestraArchivos: this.portal ? m.archivos > 0 && this.puedeEditar : m.esTitular || m.archivos > 0,
            muestraCorreo: this.enPoliza && (!!this.correoDe(m) || this.bajaPorEnviar(m)),
            textoEnviar: m.correoEnviado ? 'Reenviar correo' : 'Enviar correo'
        });
    }

    // ============================================================
    // Envío de correo (solo en la póliza)
    // ============================================================
    @track correo = { ids: [], plantilla: '', adjuntar: true, enviando: false, avance: '', errores: [], reenvio: false, fechaLimite: '', derecho: 130, copias: '' };
    plantillas = [];
    get enModalCorreo() { return this.modal === 'correo'; }
    // Pendientes del filtro actual (todas las páginas): vigentes con correo a los que no se les ha enviado.
    // Pendientes: altas, cambios y bajas cuyo correo aún no se envía (a la baja se le escribe a su correo personal).
    // Se toman de todos los asegurados (no del filtro de la tabla), porque las bajas no salen en «Vigentes».
    get pendientesCorreo() {
        return this.memo('pendientesCorreo', [this.datos],
            () => this.miembros.filter((m) => !m.correoEnviado && m.seguimientoMov !== 'Rechazado' && (this.correoDe(m) || this.bajaPorEnviar(m))));
    }
    // Sin enviar: vigentes sin correo enviado y bajas con correo personal por enviar.
    // A un registro rechazado no se le envía el correo.
    sinEnviar(m) { return !m.correoEnviado && m.seguimientoMov !== 'Rechazado' && (m.activo || !!this.correoDe(m)); }
    // Correo al que se envía: el de su contacto o cuenta; si está dado de baja, el personal que le capturaron o, si es
    // dependiente, el de su titular.
    correoDe(m) {
        if (m.activo) { return m.correo; }
        return m.correoPersonal || (!m.esTitular && m.correoTitular) || m.correo;
    }
    // Baja abierta de una solicitud: aunque no tenga correo se puede capturar al enviar.
    bajaPorEnviar(m) { return !m.activo && m.tipoMovimiento === 'Baja' && !!m.movimientoId && !m.fechaCierre && /^SOL-/.test(m.solicitud || ''); }
    async cargarPlantillas() {
        if (this.plantillas.length) { return; }
        this.plantillas = (await getPlantillasSitio()).map((t) => ({ value: t.id, clave: t.clave, label: t.carpeta ? `${t.carpeta} · ${t.nombre}` : t.nombre }));
    }
    get textoEnviarPendientes() { return `Enviar correo a pendientes (${this.pendientesCorreo.length})`; }
    // También se abre sin pendientes si hay movimientos ya enviados, para volver a enviarlos.
    get sinPendientesCorreo() { return this.pendientesCorreo.length === 0 && this.reenviablesCorreo.length === 0; }
    // Asegurados de una solicitud a los que ya se les envió el correo (se le puede volver a enviar a todo el movimiento).
    get reenviablesCorreo() {
        return this.memo('reenviablesCorreo', [this.datos], () => this.miembros.filter((m) => m.correoEnviado && !!m.solicitud
            && m.seguimientoMov !== 'Rechazado' && (this.correoDe(m) || this.bajaPorEnviar(m))));
    }
    get hayReenviables() { return this.reenviablesCorreo.length > 0; }
    // Pendientes por solicitud: se elige la solicitud (la más reciente por omisión) y solo se envía a sus pendientes; con
    // «Incluir a quienes ya lo recibieron», a todos los de la solicitud.
    solicitudesCorreo = [];
    incluirEnviados = false;
    abrirCorreoPendientes() {
        this.incluirEnviados = this.pendientesCorreo.length === 0;
        this.agruparCorreo('');
        const primera = this.solicitudesCorreo.find((s) => s.sel);
        this.concluyeFolio = '';
        this.concluyeRegistro = null;
        this.abrirCorreo(primera ? primera.ids : [], false);
    }
    // Pendientes por lotes de 100: la opción aparece cuando hay más de un lote.
    get hayMasDeUnLote() { return this.correoPorSolicitud && this.destinatarios.length > LOTE_PENDIENTES; }
    get enviaPorLotes() { return this.hayMasDeUnLote && this.correo.porLotes === true; }
    get textoPorLotes() { return `Enviar solo a los siguientes ${LOTE_PENDIENTES} (los demás quedan pendientes para el siguiente envío)`; }
    cambiarPorLotes(e) { this.correo = { ...this.correo, porLotes: e.target.checked }; }
    cambiarIncluirEnviados(e) {
        const elegida = this.solicitudesCorreo.find((s) => s.sel);
        this.incluirEnviados = e.target.checked;
        this.agruparCorreo(elegida ? elegida.key : '');
        const nueva = this.solicitudesCorreo.find((s) => s.sel);
        const ids = nueva ? nueva.ids : [];
        this.correo = { ...this.correo, ids, errores: [], pagoPendientes: null, plantilla: this.plantillaPara(ids, this.correo.plantilla) };
    }
    // Agrupa por solicitud a quienes se les envía; conserva la solicitud elegida si sigue en la lista.
    agruparCorreo(llave) {
        const lista = this.incluirEnviados ? [...this.pendientesCorreo, ...this.reenviablesCorreo] : this.pendientesCorreo;
        const porFolio = new Map();
        lista.forEach((m) => {
            const folio = m.solicitud || '';
            if (!porFolio.has(folio)) { porFolio.set(folio, []); }
            porFolio.get(folio).push(m.id);
        });
        const grupos = [...porFolio.entries()]
            .sort((a, b) => {
                if (!a[0] !== !b[0]) { return a[0] ? -1 : 1; }          // "Sin solicitud" al final
                return b[0].localeCompare(a[0], 'es', { numeric: true });  // folio más reciente primero
            });
        const hayLlave = grupos.some(([folio]) => (folio || 'sin-solicitud') === llave);
        const texto = this.incluirEnviados ? ['asegurado', 'asegurados'] : ['asegurado pendiente', 'asegurados pendientes'];
        this.solicitudesCorreo = grupos.map(([folio, ids], i) => ({
            key: folio || 'sin-solicitud', folio, ids, sel: hayLlave ? (folio || 'sin-solicitud') === llave : i === 0,
            titulo: folio || 'Sin solicitud',
            detalle: `${ids.length} ${ids.length === 1 ? texto[0] : texto[1]}`
        }));
    }
    elegirSolicitudCorreo(e) {
        const key = e.target.dataset.key;
        this.solicitudesCorreo = this.solicitudesCorreo.map((s) => ({ ...s, sel: s.key === key }));
        const elegida = this.solicitudesCorreo.find((s) => s.sel);
        const ids = elegida ? elegida.ids : [];
        this.correo = { ...this.correo, ids, errores: [], pagoPendientes: null, plantilla: this.plantillaPara(ids, this.correo.plantilla) };
    }
    get correoPorSolicitud() { return this.solicitudesCorreo.length > 0; }
    abrirCorreoAsegurado(e) {
        const m = this.miembros.find((x) => x.id === e.currentTarget.dataset.id);
        if (m) {
            this.solicitudesCorreo = [];
            this.concluyeFolio = '';
            this.concluyeRegistro = null;
            this.abrirCorreo([m.id], m.correoEnviado);
        }
    }
    async abrirCorreo(ids, reenvio) {
        clearTimeout(this._escritoTimer);
        this._escritoCorreo = null;
        // Cada vez que se abre empieza en la automática.
        this.correo = { ...this.correo, ids, reenvio, plantilla: '', enviando: false, avance: '', errores: [], cambiados: {}, pagoPendientes: null };
        this.modal = 'correo';
        try {
            await this.cargarPlantillas();
            this.correo = { ...this.correo, plantilla: this.plantillaPara(this.correo.ids, this.correo.plantilla) };
        } catch (err) {
            this.correo = { ...this.correo, errores: [this.textoError(err)] };
        }
    }
    // Por omisión, la automática (cada uno recibe la de su movimiento); la que se eligió a mano se respeta.
    plantillaPara(ids, actual) { return actual || PLANTILLA_AUTOMATICA; }
    get esAutomatica() { return this.correo.plantilla === PLANTILLA_AUTOMATICA; }
    get opcionesPlantilla() {
        return [{ value: PLANTILLA_AUTOMATICA, label: 'Automática según el movimiento' },
            ...this.plantillas.filter((p) => p.clave !== PLANTILLA_PAGO_GMM || this.conPagoDirecto)];
    }
    // Plantilla automática de un tipo de movimiento en el ramo de la póliza (null si no existe).
    plantillaAutomatica(tipo) {
        const ramo = ((this.datos && this.datos.ramo) || '').trim();
        if (!ramo || !PREFIJO_PLANTILLA[tipo]) { return null; }
        const clave = `${PREFIJO_PLANTILLA[tipo]}_${ramo}`.toLowerCase();
        const buscar = (c) => this.plantillas.find((p) => (p.clave || '').toLowerCase() === c);
        // La del cliente (p. ej. Bienvenida_GMM_Foxconn) va antes que la general del ramo.
        const cliente = ((this.datos && this.datos.clientePlantilla) || '').toLowerCase();
        return (cliente && buscar(`${clave}_${cliente}`)) || buscar(clave) || null;
    }
    // Qué plantilla le toca a cada tipo de movimiento de los destinatarios y quiénes no tienen.
    get resumenAutomatico() {
        return this.memo('resumenAutomatico', [this.destinatarios, this.plantillas, this.datos], () => this.calcularResumenAutomatico());
    }
    calcularResumenAutomatico() {
        const grupos = new Map();
        this.destinatarios.forEach((m) => {
            const tipo = PREFIJO_PLANTILLA[m.tipoMovimiento] ? m.tipoMovimiento : 'Alta';
            if (!grupos.has(tipo)) { grupos.set(tipo, []); }
            grupos.get(tipo).push(m);
        });
        const lineas = [];
        const faltan = [];
        ['Alta', 'Baja', 'Cambio'].filter((t) => grupos.has(t)).forEach((tipo) => {
            const lista = grupos.get(tipo);
            const p = this.plantillaAutomatica(tipo);
            const n = `${lista.length} ${NOMBRE_TIPO[tipo][lista.length === 1 ? 0 : 1]}`;
            if (p) { lineas.push({ key: tipo, texto: `${n} → ${p.label}` }); }
            else { faltan.push(`${n} (no hay plantilla ${PREFIJO_PLANTILLA[tipo]}_${(this.datos && this.datos.ramo) || '<ramo>'}): ${lista.map((m) => m.nombre).join(', ')}`); }
        });
        return { lineas, faltan, alguna: lineas.length > 0 };
    }
    get lineasAutomatica() { return this.resumenAutomatico.lineas; }
    get faltanAutomatica() { return this.resumenAutomatico.faltan.map((t, i) => ({ key: String(i), texto: t })); }
    get hayFaltanAutomatica() { return this.esAutomatica && this.resumenAutomatico.faltan.length > 0; }
    // Bajas: el correo al que se envía se puede cambiar (el de un dependiente es, por omisión, el de su titular).
    get bajasCorreo() {
        return this.memo('bajasCorreo', [this.datos, this.correo.ids, this.correo.cambiados], () => this.calcularBajasCorreo());
    }
    calcularBajasCorreo() {
        const ids = new Set(this.correo.ids);
        const cambiados = this.correo.cambiados || {};
        return this.miembros.filter((m) => ids.has(m.id) && !m.activo).map((m) => ({
            id: m.id, nombre: m.nombre,
            valor: cambiados[m.id] !== undefined ? cambiados[m.id] : (this.correoDe(m) || ''),
            nota: m.esTitular ? 'Titular' : `${m.parentesco || 'Dependiente'} de ${m.titularNombre || 'su titular'}`
                + (!m.correoPersonal && m.correoTitular ? ': le llega a su titular' : '')
        }));
    }
    get hayBajasCorreo() { return !this.esPagoGmm && this.bajasCorreo.length > 0; }
    // Lo que se escribe en la ventana (correo de una baja, copias) se aplica al dejar de escribir, no en cada tecla: cada
    // cambio vuelve a calcular a quién se envía.
    cambiarCorreoBaja(e) { this.escribirCorreo({ cambiados: { [e.target.dataset.id]: (e.detail.value || '').trim() } }); }
    escribirCorreo(cambio) {
        const p = this._escritoCorreo || {};
        this._escritoCorreo = { ...p, ...cambio, cambiados: { ...(p.cambiados || {}), ...(cambio.cambiados || {}) } };
        clearTimeout(this._escritoTimer);
        // eslint-disable-next-line @lwc/lwc/no-async-operation
        this._escritoTimer = setTimeout(() => this.aplicarEscritoCorreo(), ESPERA_ESCRITURA);
    }
    aplicarEscritoCorreo() {
        clearTimeout(this._escritoTimer);
        const p = this._escritoCorreo;
        this._escritoCorreo = null;
        if (!p) { return; }
        const cambiados = Object.keys(p.cambiados).length ? { ...(this.correo.cambiados || {}), ...p.cambiados } : this.correo.cambiados;
        const resto = { ...p };
        delete resto.cambiados;
        this.correo = { ...this.correo, ...resto, cambiados };
    }
    // Correo final de cada destinatario ('' = no se le envía).
    correoFinal(m) {
        const c = (this.correo.cambiados || {})[m.id];
        return (!m.activo && c !== undefined ? c : this.correoDe(m)) || '';
    }
    get destinatarios() {
        return this.memo('destinatarios', [this.datos, this.correo.ids, this.correo.cambiados, this.esPagoGmm, this.solicitudesCorreo, this.correo.pagoPendientes], () => {
            const ids = new Set(this.correo.ids);
            if (this.esPagoGmm) { return this.titularesPago(ids); }
            return this.miembros.filter((m) => ids.has(m.id) && this.correoFinal(m));
        });
    }
    cambiarPlantilla(e) { this.correo = { ...this.correo, plantilla: e.detail.value }; }
    cambiarAdjuntar(e) { this.correo = { ...this.correo, adjuntar: e.target.checked }; }
    // Renovación de GMM contributorio: va a cada titular con su familia (los dependientes no reciben uno propio).
    get esRenovacionGmm() {
        const t = this.plantillas.find((p) => p.value === this.correo.plantilla);
        return !!t && t.clave === PLANTILLA_RENOVACION_GMM;
    }
    get esPagoGmm() {
        const t = this.plantillas.find((p) => p.value === this.correo.plantilla);
        return !!t && t.clave === PLANTILLA_PAGO_GMM;
    }
    get conPagoDirecto() {
        return this.interno && POLIZAS_PAGO_DIRECTO.split(',').some((p) => p.trim() === (this.datos && this.datos.nombre));
    }
    // Pago directo: a los titulares vigentes de la solicitud elegida, aunque ya hayan recibido otro correo (la bienvenida), o al
    // titular del asegurado desde el que se abrió la ventana.
    titularesPago(ids) {
        const elegida = this.solicitudesCorreo.find((s) => s.sel);
        const familias = new Set(this.miembros.filter((m) => ids.has(m.id)).map((m) => this.familiaDe(m)));
        const titulares = this.miembros.filter((m) => m.esTitular && m.activo && this.correoDe(m)
            && (familias.has(m.id) || (elegida && (m.solicitud || '') === elegida.folio)));
        // Al reintentar, solo los que no se pudieron enviar.
        const faltan = this.correo.pagoPendientes;
        return faltan ? titulares.filter((m) => faltan.includes(m.id)) : titulares;
    }
    get esPorTitular() { return this.esRenovacionGmm || this.esPagoGmm; }
    get noEsPorTitular() { return !this.esPorTitular; }
    cambiarRenovacion(e) {
        const campo = e.target.dataset.campo;
        if (campo === 'copias') { this.escribirCorreo({ copias: e.detail.value }); return; }
        this.correo = { ...this.correo, [campo]: e.detail.value };
    }
    get textoDestinatarios() {
        const d = this.destinatarios;
        if (this.esPagoGmm && d.length !== 1 && !this.enviaPorLotes) {
            return `Se enviará a ${d.length} titulares vigentes con correo, también a quienes ya recibieron otro correo.`;
        }
        const elegida = this.solicitudesCorreo.find((s) => s.sel);
        const deSolicitud = this.concluyeFolio ? ` del movimiento ${this.concluyeFolio.replace(/^SOL-/i, '')}` : elegida ? ` de ${elegida.folio ? 'la solicitud ' + elegida.folio : 'los registros sin solicitud'}` : '';
        if (this.enviaPorLotes) {
            return `Se enviará a ${LOTE_PENDIENTES} de ${d.length} asegurados${deSolicitud}; los demás quedan pendientes para el siguiente envío.`;
        }
        if (d.length === 1) { return `Se enviará a ${d[0].nombre} (${this.correoFinal(d[0])})${deSolicitud}.`; }
        if (this.correoPorSolicitud && this.incluirEnviados) {
            return `Se enviará a ${d.length} asegurados${deSolicitud} con correo, también a quienes ya lo recibieron.`;
        }
        return `Se enviará a ${d.length} asegurados${deSolicitud} con correo que aún no lo reciben.`;
    }
    get textoElegirSolicitud() {
        return this.incluirEnviados ? 'Elige la solicitud: el correo sale a todos sus asegurados con correo.'
            : 'Elige la solicitud: el correo sale solo a sus asegurados pendientes.';
    }
    get avisoReenvio() { return this.correo.reenvio && !this.esPagoGmm ? 'A este asegurado ya se le envió un correo; se enviará de nuevo.' : ''; }
    get hayErroresCorreo() { return this.correo.errores.length > 0; }
    get erroresCorreo() { return this.correo.errores.map((t, i) => ({ key: String(i), texto: t })); }
    get sinEnviarCorreo() { return !this.correo.plantilla || !this.destinatarios.length || (this.esAutomatica && !this.resumenAutomatico.alguna) || this.correo.enviando || (this.esPorTitular && !this.correo.fechaLimite); }
    get textoBotonCorreo() { return this.correo.enviando ? 'Enviando…' : (this.concluye && !this.esPagoGmm ? 'Enviar y concluir' : 'Enviar'); }
    // Avance del envío en la ventana: barra con el porcentaje mientras se envía por bloques.
    get avanceCorreoVisible() { return this.correo.enviando || !!this.correo.avance; }
    get conProgresoCorreo() { return typeof this.correo.progreso === 'number'; }
    get textoAvanceCorreo() {
        const t = this.correo.avance || 'Enviando…';
        return this.correo.enviando && this.conProgresoCorreo ? `${t} No cierres esta ventana.` : t;
    }
    async enviarCorreos() {
        this.aplicarEscritoCorreo();
        const validos = [...this.template.querySelectorAll('.correo-baja')].reduce((ok, c) => c.reportValidity() && ok, true);
        if (!validos) { return; }
        const { plantilla, adjuntar } = this.correo;
        const cambiados = this.correo.cambiados || {};
        // Por lotes: solo los siguientes 100; los demás siguen pendientes para el siguiente envío.
        const destinatarios = this.enviaPorLotes ? this.destinatarios.slice(0, LOTE_PENDIENTES) : this.destinatarios;
        const ids = destinatarios.map((m) => m.id);
        // Solo los que se cambiaron: quedan como el correo personal de la baja.
        const correos = {};
        destinatarios.filter((m) => !m.activo && cambiados[m.id] && cambiados[m.id] !== this.correoDe(m)).forEach((m) => { correos[m.id] = cambiados[m.id]; });
        const lote = adjuntar && !this.esPagoGmm ? LOTE_CORREO_ADJUNTOS : LOTE_CORREO;
        // Límite diario de correos de Salesforce: cada asegurado cuenta uno más uno por cada copia. Si no alcanza para
        // todos, se avisa antes de empezar y solo se envía a los que caben (los demás quedan pendientes para otro día).
        let paraEnviar = ids;
        if (this.interno) {
            const copias = (this.correo.copias || '').split(/[,;\s]+/).filter((x) => x.includes('@')).length;
            const porAsegurado = 1 + copias;
            let cupo = null;
            try { cupo = await cupoCorreos(); } catch (e) { cupo = null; }
            if (cupo !== null && cupo !== undefined && ids.length * porAsegurado > cupo) {
                const caben = Math.floor(cupo / porAsegurado);
                if (!caben) {
                    this.toast('Límite diario de correos', `Salesforce ya no permite enviar más correos hoy (quedan ${cupo}). Intenta mañana.`, 'error');
                    return;
                }
                const ok = await LightningConfirm.open({
                    label: 'Límite diario de correos', theme: 'warning',
                    message: `Hoy solo quedan ${cupo} correos en Salesforce y este envío necesita ${ids.length * porAsegurado}`
                        + (copias ? ` (${ids.length} asegurados con ${copias} copia${copias === 1 ? '' : 's'} cada uno)` : '')
                        + `. Se enviará a ${caben} de ${ids.length} asegurados; los demás quedan pendientes para enviarlos otro día. ¿Continuar?`
                });
                if (!ok) { return; }
                paraEnviar = ids.slice(0, caben);
            }
        }
        // Envío grande: en segundo plano, por lotes en el servidor.
        if (this.interno && !this.esPorTitular && !this.concluye && paraEnviar.length > ENVIO_EN_SEGUNDO_PLANO) {
            this.correo = { ...this.correo, enviando: true, errores: [], avance: 'Iniciando el envío…', progreso: 0 };
            try {
                const jobId = await enviarCorreoEnSegundoPlano({ policyId: this._recordId, participanteIds: paraEnviar,
                    plantillaId: plantilla === PLANTILLA_AUTOMATICA ? null : plantilla, adjuntarArchivos: adjuntar,
                    correosJson: Object.keys(correos).length ? JSON.stringify(correos) : null, copias: this.correo.copias || null });
                this.correo = { ...this.correo, enviando: false, avance: '', progreso: null };
                this.modal = null;
                this.seguirEnvio(jobId, paraEnviar.length, ids.length - paraEnviar.length);
                this.toast('Envío de correos', `Se están enviando ${paraEnviar.length} correos en segundo plano. Puedes seguir trabajando o cerrar la pantalla; `
                    + 'al terminar quedará el resumen en una tarea de la póliza y te llegará por correo.', 'info');
            } catch (err) {
                this.correo = { ...this.correo, enviando: false, avance: '', progreso: null, errores: [this.textoError(err)] };
            }
            return;
        }
        let enviados = 0;
        const errores = [];
        // Movimientos que quedaron Concluidos al enviar (ya no tienen registros abiertos) y el aviso del resumen al cliente.
        const concluidos = [];
        const avisos = [];
        const esPago = this.esPagoGmm;
        const pagoEnviados = new Set();
        this.correo = { ...this.correo, enviando: true, errores: [], progreso: 0, avance: `Enviando 0 de ${paraEnviar.length}…` };
        // Un bloque que pasa un límite de Apex (CPU o memoria, sobre todo con adjuntos) se reintenta en dos mitades; si se
        // acaba el cupo diario de correos o hay otro error, el envío se detiene y los que faltan quedan pendientes.
        const enviarBloque = async (bloque) => {
            try {
                const r = esPago
                    ? await enviarPagoGmm({ policyId: this._recordId, participanteIds: bloque, fechaLimite: this.correo.fechaLimite, copias: this.correo.copias || null })
                    : this.esRenovacionGmm
                    ? await enviarRenovacionGmmSitio({ policyId: this._recordId, participanteIds: bloque,
                        fechaLimite: this.correo.fechaLimite, derecho: this.correo.derecho, copias: this.correo.copias })
                    : await enviarCorreoSitio({ policyId: this._recordId, participanteIds: bloque, plantillaId: plantilla === PLANTILLA_AUTOMATICA ? null : plantilla, adjuntarArchivos: adjuntar,
                        correosJson: Object.keys(correos).length ? JSON.stringify(correos) : null, copias: this.correo.copias || null });
                enviados += r.enviados || 0;
                errores.push(...(r.errores || []));
                (r.enviadosIds || []).forEach((x) => pagoEnviados.add(x));
                concluidos.push(...(r.concluidos || []));
                if (r.aviso) { avisos.push(r.aviso); }
                return true;
            } catch (err) {
                const msg = this.textoError(err);
                if (bloque.length > 1 && /cpu|time limit|heap/i.test(msg)) {
                    const mitad = Math.ceil(bloque.length / 2);
                    return (await enviarBloque(bloque.slice(0, mitad))) && enviarBloque(bloque.slice(mitad));
                }
                errores.push(/single_email_limit|email limit/i.test(msg)
                    ? 'Se alcanzó el límite diario de correos de Salesforce; los que faltan quedan pendientes para mañana.' : msg);
                return false;
            }
        };
        for (let i = 0; i < paraEnviar.length; i += lote) {
            this.correo = { ...this.correo, avance: `Enviando ${Math.min(i + lote, paraEnviar.length)} de ${paraEnviar.length}…`,
                progreso: Math.round((i / paraEnviar.length) * 100) };
            // eslint-disable-next-line no-await-in-loop
            if (!(await enviarBloque(paraEnviar.slice(i, i + lote)))) { break; }
            this.correo = { ...this.correo, progreso: Math.round((Math.min(i + lote, paraEnviar.length) / paraEnviar.length) * 100) };
        }
        if (paraEnviar.length < ids.length) {
            errores.push(`${ids.length - paraEnviar.length} asegurados no se enviaron hoy por el límite diario de correos; quedan pendientes.`);
        }
        this.correo = { ...this.correo, enviando: false, avance: '', progreso: null, errores };
        if (esPago) {
            // El pago no marca el correo como enviado ni concluye registros: la bienvenida sigue pendiente.
            if (enviados) {
                this.toast('Datos de pago enviados', `Se enviaron a ${enviados} titular${enviados === 1 ? '' : 'es'}`
                    + (errores.length ? `; ${errores.length} no se pudieron enviar.` : '. El detalle quedó en una tarea de la póliza.'),
                    errores.length ? 'warning' : 'success');
            }
            if (errores.length) { this.correo = { ...this.correo, pagoPendientes: ids.filter((x) => !pagoEnviados.has(x)) }; return; }
            this.concluyeFolio = '';
            this.concluyeRegistro = null;
            this.modal = null;
            return;
        }
        if (enviados) {
            // Al enviarse, el registro de cada uno queda Concluido y el movimiento que ya no tiene registros abiertos también (lo
            // hace el servidor).
            const n = `${enviados} asegurado${enviados === 1 ? '' : 's'}`;
            const movs = concluidos.map((f) => f.replace(/^SOL-/i, ''));
            const textoMovs = movs.length ? ` ${movs.length === 1 ? 'El movimiento' : 'Los movimientos'} ${movs.join(', ')}`
                + ` quedó${movs.length === 1 ? '' : 'aron'} Concluido${movs.length === 1 ? '' : 's'}.` : '';
            this.toast('Correo enviado', `Se envió a ${n} y su registro quedó Concluido`
                + (errores.length ? `; ${errores.length} no se pudieron enviar.` : '.') + textoMovs + (avisos.length ? ' ' + avisos.join(' ') : ''),
                errores.length ? 'warning' : 'success');
            await this.cargar();
        }
        if (errores.length && !this.correo.reenvio) {
            // Solo quedan los que no se pudieron: al reintentar no se repite a quien ya lo recibió.
            const pendientes = new Set(this.pendientesCorreo.map((m) => m.id));
            this.correo = { ...this.correo, ids: ids.filter((x) => pendientes.has(x)) };
        }
        if (errores.length) { return; }
        // Si el movimiento ya quedó Concluido al enviar, no se vuelve a concluir (ni se repite el resumen al cliente).
        if (this.concluye && !(this.concluyeFolio && concluidos.includes(this.concluyeFolio))) { await this.concluirSolicitud(); return; }
        this.concluyeFolio = '';
        this.concluyeRegistro = null;
        this.modal = null;
    }
    textoError(e) { return (e && e.body && e.body.message) || (e && e.message) || 'Ocurrió un error inesperado.'; }
    // Avance de un envío en segundo plano: se revisa cada pocos segundos mientras la pantalla está abierta.
    seguirEnvio(jobId, total, sinCupo) {
        this.detenerSeguimiento();
        this.envioFondo = { texto: `Enviando ${total} correos en segundo plano…`, progreso: 0 };
        const revisar = async () => {
            let e;
            try { e = await estadoEnvio({ jobId }); } catch (err) { return; }
            if (!e.terminado) {
                this.envioFondo = { texto: `Enviando ${total} correos en segundo plano: lote ${e.procesados || 0} de ${e.total || '…'}.`,
                    progreso: e.total ? Math.round(((e.procesados || 0) / e.total) * 100) : 0 };
                return;
            }
            this.detenerSeguimiento();
            this.envioFondo = null;
            await this.cargar();
            const enviados = this.miembros.filter((m) => m.correoEnviado).length;
            this.toast('Envío de correos terminado', (e.estado === 'Completed'
                ? 'Terminó el envío en segundo plano.' : `El envío en segundo plano terminó con estado ${e.estado}${e.detalle ? ': ' + e.detalle : ''}.`)
                + ' El resumen (enviados y los que no) quedó en una tarea de la póliza y te llegó por correo.'
                + (sinCupo ? ` ${sinCupo} asegurados quedaron pendientes por el límite diario de correos.` : '')
                + ` Asegurados con correo enviado en la póliza: ${enviados}.`, e.estado === 'Completed' && !e.errores ? 'success' : 'warning');
        };
        // eslint-disable-next-line @lwc/lwc/no-async-operation
        this._seguimiento = setInterval(revisar, REVISAR_ENVIO);
    }
    detenerSeguimiento() {
        if (this._seguimiento) { clearInterval(this._seguimiento); this._seguimiento = null; }
    }
    disconnectedCallback() { this.detenerSeguimiento(); }
    fechaHora(v) {
        if (!v) { return ''; }
        const d = new Date(v);
        return isNaN(d) ? '' : d.toLocaleString('es-MX', { day: '2-digit', month: '2-digit', year: 'numeric', hour: '2-digit', minute: '2-digit' });
    }
    get totalPaginable() {
        if (!this.agrupado) { return this.filtrados.length; }
        return this.filtradosAgrupados.reduce((t, g) => t + (this.estaColapsada(g.folio) ? 0 : g.lista.length), 0);
    }
    get paginas() { return Math.max(1, Math.ceil(this.totalPaginable / POR_PAGINA)); }
    get textoPagina() { return `Página ${this.pagina} de ${this.paginas} · ${this.filtrados.length} asegurados`; }
    get sinAnterior() { return this.pagina <= 1; }
    get sinSiguiente() { return this.pagina >= this.paginas; }
    anterior() { if (this.pagina > 1) { this.pagina--; } }
    siguiente() { if (this.pagina < this.paginas) { this.pagina++; } }

    handleSeleccion(e) {
        const id = e.target.dataset.id;
        const s = new Set(this.seleccion);
        if (e.target.checked) { s.add(id); } else { s.delete(id); }
        this.seleccion = s;
    }
    get totalSeleccion() { return this.seleccion.size; }
    get sinSeleccion() { return this.seleccion.size === 0; }
    get textoBajaSeleccion() { return `Dar de baja (${this.seleccion.size})`; }

    async handleTraer() {
        if (this.miembros.length) {
            const ok = await LightningConfirm.open({
                message: 'El censo actual de la oportunidad se reemplazará con los asegurados vigentes de la póliza anterior. ¿Continuar?',
                variant: 'header', label: 'Traer asegurados', theme: 'warning'
            });
            if (!ok) { return; }
        }
        this.cargando = true;
        try {
            const n = await traerDePoliza({ opportunityId: this._recordId, reemplazar: true });
            this.toast('Renovación', `Censo de la renovación: ${n} asegurados de la póliza anterior.`, 'success');
            await this.cargar();
            this.avisarCambio();
        } catch (e) {
            this.mostrarError(e);
        } finally {
            this.cargando = false;
        }
    }

    // ============================================================
    // Modales: baja, alta y cambio
    // ============================================================
    get enModalBaja() { return this.modal === 'baja'; }
    get enModalAlta() { return this.modal === 'alta'; }
    get enModalCambio() { return this.modal === 'cambio'; }
    // ============================================================
    // Detalle del cambio (solo consulta): lo que se pidió cambiar, dato por dato.
    // ============================================================
    detalleCambio = null;
    get enModalDetalleCambio() { return this.modal === 'detalleCambio'; }
    verDetalleCambio(e) {
        const { detalle, titulo } = e.currentTarget.dataset;
        const filas = String(detalle || '').split(/\r?\n/).map((x) => x.trim()).filter((x) => x).map((linea, i) => {
            const dp = linea.indexOf(': ');
            const resto = dp > 0 ? linea.slice(dp + 2) : '';
            const fl = resto.indexOf(' → ');
            return fl >= 0
                ? { key: `c${i}`, conFlecha: true, campo: linea.slice(0, dp), antes: resto.slice(0, fl), despues: resto.slice(fl + 3) }
                : { key: `c${i}`, conFlecha: false, texto: linea };
        });
        this.detalleCambio = { titulo: titulo || '', filas };
        this.modal = 'detalleCambio';
    }
    get hayModal() { return !!this.modal; }
    get enModalArchivos() { return this.modal === 'archivos'; }

    // ============================================================
    // Archivos del asegurado
    // ============================================================
    async abrirArchivos(e) {
        const id = e.currentTarget.dataset.id;
        const m = this.miembros.find((x) => x.id === id);
        if (!m || (!m.esTitular && !m.archivos)) { return; }
        this.archivos = { id, nombre: m.nombre, destinoId: null, lista: [], cargando: true };
        this.modal = 'archivos';
        await this.cargarArchivos();
    }
    async cargarArchivos() {
        const id = this.archivos.id;
        try {
            const r = await archivosAseguradoSitio({ registroId: id });
            if (this.archivos.id !== id) { return; }
            this.archivos = { ...this.archivos, destinoId: r.destinoId, lista: r.archivos || [], cargando: false };
            // Actualiza el contador del botón en la lista.
            this.datos = { ...this.datos, miembros: this.miembros.map((x) => (x.id === id ? { ...x, archivos: this.archivos.lista.length } : x)) };
        } catch (err) {
            this.archivos = { ...this.archivos, cargando: false };
            this.mostrarError(err);
        }
    }
    async archivosSubidos(e) {
        const n = (e.detail.files || []).length;
        this.toast('Archivos', `${n} archivo(s) adjuntado(s).`, 'success');
        this.archivos = { ...this.archivos, cargando: true };
        const id = this.archivos.id;
        // Sin certificado: toma el del archivo si por su nombre o su contenido es de este asegurado.
        const certificados = [];
        const listados = [];
        for (const f of e.detail.files || []) {
            // eslint-disable-next-line no-await-in-loop
            const contenido = this.portal ? null : await this.contenidoSubido(f);
            if (contenido && contenido.listado) { listados.push(contenido.listado); continue; }
            const certificado = this.detectar(f.name, contenido).id === id ? this.certificadoNuevo(id, f.name, contenido) : '';
            if (certificado) { certificados.push({ registroId: id, certificado }); }
        }
        await this.cargarArchivos();
        if (certificados.length || listados.length) {
            await this.guardarCertificados(certificados);
            for (const l of listados) {
                // eslint-disable-next-line no-await-in-loop
                await this.aplicarListado(l);
            }
            await this.cargar();
        }
    }
    get archivosLista() {
        return this.archivos.lista.map((a) => ({
            ...a,
            titulo: a.titulo + (a.tipo ? '.' + a.tipo : ''),
            icono: this.iconoArchivo(a.tipo),
            textoEliminar: `Eliminar ${a.titulo + (a.tipo ? '.' + a.tipo : '')}`,
            detalle: [a.tipo ? a.tipo.toUpperCase() : '', this.tamanoTxt(a.tamano), a.fecha ? fechaVisible(a.fecha) : ''].filter((x) => x).join(' · ')
        }));
    }
    get hayArchivos() { return this.archivos.lista.length > 0; }
    get textoArchivos() { return `Archivos adjuntos (${this.archivos.lista.length})`; }
    // Elimina un archivo de la ventana del asegurado (solo en Salesforce), con confirmación.
    async eliminarArchivoAdjunto(e) {
        const { id, titulo } = e.currentTarget.dataset;
        if (!id || this.portal) { return; }
        const ok = await LightningConfirm.open({
            message: `Se eliminará «${titulo}» de Salesforce y ya no se podrá recuperar. ¿Continuar?`,
            variant: 'header', label: 'Eliminar archivo', theme: 'warning'
        });
        if (!ok) { return; }
        this.archivos = { ...this.archivos, cargando: true };
        try {
            await eliminarArchivo({ registroId: this.archivos.id, documentoId: id });
            this.toast('Archivos', `Se eliminó «${titulo}».`, 'success');
        } catch (err) {
            this.mostrarError(err);
        }
        await this.cargarArchivos();
    }
    // Vista previa de un archivo adjunto (no confundir con verArchivo, que abre la carga del censo).
    async previsualizarArchivo(e) {
        e.preventDefault();
        const id = e.currentTarget.dataset.id;
        if (!id) { return; }
        if (this.portal) {
            // En el sitio el archivo se descarga (el usuario del sitio no tiene acceso directo a él).
            try {
                await descargarDocumento(id, this.template.querySelector('.mov-archivos'), this.archivos.id);
            } catch (err) {
                this.mostrarError(err);
            }
            return;
        }
        this[NavigationMixin.Navigate]({ type: 'standard__namedPage', attributes: { pageName: 'filePreview' },
            state: { selectedRecordId: id } });
    }
    iconoArchivo(tipo) {
        const t = String(tipo || '').toLowerCase();
        if (t === 'pdf') { return 'doctype:pdf'; }
        if (t === 'csv') { return 'doctype:csv'; }
        if (['xls', 'xlsx'].includes(t)) { return 'doctype:excel'; }
        if (['doc', 'docx'].includes(t)) { return 'doctype:word'; }
        if (['png', 'jpg', 'jpeg', 'gif', 'webp'].includes(t)) { return 'doctype:image'; }
        if (t === 'zip') { return 'doctype:zip'; }
        if (t === 'txt') { return 'doctype:txt'; }
        return 'doctype:unknown';
    }
    tamanoTxt(b) {
        if (b == null) { return ''; }
        if (b < 1024) { return `${b} B`; }
        if (b < 1024 * 1024) { return `${Math.round(b / 1024)} KB`; }
        return `${(b / 1024 / 1024).toFixed(1)} MB`;
    }
    cerrarModal() {
        if (this.modal === 'archivosVarios' && this.subiendoVarios) { return; }
        if (this.modal === 'correo' && this.correo.enviando) { return; }
        if (this.modal === 'archivosVarios' && this.totalSubidos) {
            this.toast('Archivos', 'Los archivos que no se adjuntaron se quedaron en la póliza.', 'info');
        }
        this.modal = null;
        this.concluyeFolio = '';
        this.concluyeRegistro = null;
        this.form = {};
        this.varios = { filas: [], cargando: false };
    }

    // ============================================================
    // Varios archivos de distintas personas: se detecta a quién va cada uno por el nombre del archivo.
    // ============================================================
    @track varios = { filas: [], cargando: false };
    get enModalArchivosVarios() { return this.modal === 'archivosVarios'; }
    // La de varios archivos va más ancha: cada renglón trae el nombre del archivo, la persona y cómo se detectó.
    get claseModal() { return 'slds-modal slds-fade-in-open' + (this.enModalArchivosVarios ? ' slds-modal_large' : ''); }
    abrirArchivosVarios() {
        clearTimeout(this._refrescoFilas);
        this._refrescoFilas = null;
        this._cambiosFilas = null;
        this.varios = { filas: [], cargando: false };
        this.modal = 'archivosVarios';
    }
    // Archivos grandes con el componente estándar (máximo 10 por selección).
    archivosVariosSubidos(e) {
        const nuevos = (e.detail.files || []).map((f) => {
            const d = this.detectar(f.name, null);
            return { key: f.documentId, documentId: f.documentId, nombre: f.name, registroId: d.id, deteccion: d.como, estado: 'listo' };
        });
        this.varios = { ...this.varios, filas: [...this.varios.filas, ...nuevos] };
        nuevos.forEach((n) => this.contenidoSubido({ documentId: n.documentId, name: n.nombre }).then((c) => this.ponerContenido(n.key, c)));
    }
    // Selección sin límite de cantidad: cada archivo se sube por separado a la póliza.
    elegirArchivosVarios() {
        const input = this.template.querySelector('input.varios-input');
        if (input) { input.value = null; input.click(); }
    }
    archivosElegidos(e) {
        this.subirVarios([...(e.target.files || [])]);
    }
    arrastrarSobre(e) { e.preventDefault(); }
    soltarArchivos(e) {
        e.preventDefault();
        this.subirVarios([...((e.dataTransfer && e.dataTransfer.files) || [])]);
    }
    async subirVarios(archivos) {
        if (!archivos.length) { return; }
        // Aviso inmediato: con cientos o miles de archivos, revisar sus nombres tarda.
        this.varios = { ...this.varios, preparando: `Revisando ${archivos.length.toLocaleString('es-MX')} archivo(s)…` };
        await respiro();
        // Los File se guardan fuera del estado reactivo.
        const porKey = new Map();
        const nuevos = [];
        const sello = Date.now();
        for (let i = 0; i < archivos.length; i++) {
            const f = archivos[i];
            const d = this.detectar(f.name, null);
            const grande = f.size > MAX_ARCHIVO_LOTE;
            const key = `n${sello}-${i}`;
            porKey.set(key, f);
            nuevos.push({
                key, documentId: null, nombre: f.name, registroId: d.id, deteccion: d.como,
                estado: grande ? 'error' : 'pendiente',
                error: grande ? 'Pesa más de 3 MB: súbelo con «Archivos de más de 3 MB».' : ''
            });
            if ((i + 1) % 100 === 0) {
                this.varios = { ...this.varios, preparando: `Revisando nombres: ${(i + 1).toLocaleString('es-MX')} de ${archivos.length.toLocaleString('es-MX')}…` };
                // eslint-disable-next-line no-await-in-loop
                await respiro();
            }
        }
        this.varios = { ...this.varios, preparando: '', filas: [...this.varios.filas, ...nuevos] };
        const cola = nuevos.filter((n) => n.estado === 'pendiente');
        // Hasta 6 archivos subiendo a la vez.
        const trabajador = async () => {
            while (cola.length) {
                const n = cola.shift();
                this.actualizarFila(n.key, { estado: 'subiendo' });
                try {
                    // Se valida también por lo que dice el PDF (su nombre puede no tener nada que ver); se lee mientras sube.
                    const archivo = porKey.get(n.key);
                    const [contenido, documentId] = await Promise.all([
                        this.contenidoDe(archivo),
                        this.leerBase64(archivo).then((base64) => subirArchivo({ recordId: this._recordId, nombre: n.nombre, base64 }))
                    ]);
                    this.ponerContenido(n.key, contenido);
                    this.actualizarFila(n.key, { estado: 'listo', documentId });
                } catch (err) {
                    this.actualizarFila(n.key, { estado: 'error',
                        error: (err && err.body && err.body.message) || (err && err.message) || 'No se pudo subir.' });
                }
            }
        };
        await Promise.all(Array.from({ length: 6 }, () => trabajador()));
        this.aplicarCambiosFilas();
    }
    // ===== Contenido del PDF: a quién corresponde, su certificado y su póliza, o el listado del movimiento.
    async contenidoDe(archivo) {
        if (!archivo || !/\.pdf$/i.test(archivo.name || '')) { return null; }
        try {
            const texto = (await paginasPdf(this, archivo, null, () => MAX_PAGINAS_PDF)).join('\n');
            if (!texto.trim()) { return null; }
            const listado = listadoMovimiento(texto);
            if (listado) { return { listado, poliza: listado.poliza }; }
            return { ...datosDocumento(texto), ...this.personaPorContenido(texto) };
        } catch (err) {
            // Sin texto (escaneado) o protegido: se queda con lo que dice el nombre.
            return null;
        }
    }
    // Archivo que subió el componente estándar (no da su contenido): se lee de Salesforce.
    async contenidoSubido(f) {
        if (!/\.pdf$/i.test(f.name || '')) { return null; }
        try {
            const base64 = await contenidoPdf({ documentId: f.documentId });
            if (!base64) { return null; }
            const bytes = Uint8Array.from(atob(base64), (c) => c.charCodeAt(0));
            return await this.contenidoDe({ name: f.name, arrayBuffer: async () => bytes.buffer });
        } catch (err) {
            return null;
        }
    }
    ponerContenido(key, contenido) {
        const fila = this.filaVarios(key);
        if (!fila || !contenido) { return; }
        if (fila.deteccion === 'Asignado a mano' || fila.deteccion === 'Sin asignar') { this.actualizarFila(key, { contenido }); return; }
        const d = this.detectar(fila.nombre, contenido);
        this.actualizarFila(key, { contenido, registroId: d.id, deteccion: d.como });
    }
    // Persona (titular o dependiente) que nombra el documento: por RFC, por su nombre completo en un renglón o por su certificado.
    personaPorContenido(texto) {
        const lineas = this.fold(texto).split('\n').map((l) => l.split(/[^a-z0-9]+/).filter((t) => t).slice(0, 80)).filter((l) => l.length);
        const { certificado } = datosDocumento(texto);
        const cert = this.fold(certificado);
        // Con el índice, cada documento se revisa una sola vez (no una vez por cada persona de la póliza).
        const indice = this.indicePersonas;
        const rfcs = new Set();
        const conNombre = new Set();
        lineas.forEach((l) => {
            this.trozos(l.join(''), rfcs);
            this.pegadosEn(l, indice, conNombre);
        });
        const hallados = [];
        indice.personas.forEach((p) => {
            const m = p.m;
            let puntos = 0;
            if (p.rfc && rfcs.has(p.rfc)) { puntos = 100; }
            else if (conNombre.has(p)) { puntos = 90; }
            if (cert && cert === p.cert) { puntos += puntos ? 5 : 70; }
            if (puntos && m.activo) { puntos += 0.5; }
            if (puntos) { hallados.push({ m, puntos }); }
        });
        const { mejor } = this.mejorPersona(hallados);
        return { personaId: mejor ? mejor.m.id : null };
    }
    // Por el nombre del archivo y por su contenido; si no coinciden, manda lo que dice el documento, salvo dentro de una
    // misma familia: el certificado o la tarjeta de un dependiente traen el RFC de su titular, y el nombre del archivo
    // («0000102614_CERT_JAQUEZRUIZVELASCOJULIAN ANDRE_...») dice de qué integrante es.
    detectar(nombreArchivo, contenido) {
        // El listado trae a varias personas: se queda en la póliza.
        if (contenido && contenido.listado) { return { id: null, como: 'Listado del movimiento' }; }
        const porCertificado = this.detectarPorCertificado(nombreArchivo, contenido);
        if (porCertificado) { return porCertificado; }
        const porNombre = this.detectarPersona(nombreArchivo);
        if (!contenido) { return porNombre; }
        if (!contenido.personaId) { return porNombre; }
        if (porNombre.id === contenido.personaId) { return { id: porNombre.id, como: `${porNombre.como} y contenido` }; }
        if (porNombre.id && this.mismaFamilia(porNombre.id, contenido.personaId)) {
            return { id: porNombre.id, como: `${porNombre.como} (el documento es de su familia)` };
        }
        return { id: contenido.personaId, como: porNombre.id ? 'Por contenido (el nombre del archivo es de otra persona)' : 'Por contenido' };
    }
    // En una póliza manda la póliza y el certificado del documento: solo puede ser de la familia que tiene ese certificado, y el
    // nombre dice de qué integrante es (sin nombre, del titular). Si nadie lo tiene, no se asigna, salvo a quien aún no tiene
    // certificado. null = el documento no trae certificado: se busca por RFC o nombre.
    detectarPorCertificado(nombreArchivo, contenido) {
        if (!this.enPoliza) { return null; }
        if (this.otraPolizaDe(nombreArchivo, contenido)) { return { id: null, como: 'Es de otra póliza' }; }
        const cert = this.certificadoDocumento(nombreArchivo, contenido);
        if (!cert) { return null; }
        const hallados = this.hallarPersonas(nombreArchivo).filter((h) => h.como !== 'Por certificado');
        const delContenido = (contenido && this.miembroPorId.get(contenido.personaId)) || null;
        // Con los dados de baja: sus documentos (p. ej. el de la baja) también son de ellos.
        const familia = this.certificadosPoliza.personas.get(this.claveCertificado(cert)) || [];
        const general = this.mejorPersona(hallados).mejor;
        const nombrada = (general && general.m) || delContenido;
        if (!familia.length) {
            const max = Math.max(...hallados.map((h) => h.puntos));
            const sinCert = this.mejorPersona(hallados.filter((h) => h.puntos === max && !this.certificadoFamilia(h.m))).mejor;
            const nueva = sinCert ? sinCert.m : (!hallados.length && delContenido && !this.certificadoFamilia(delContenido) ? delContenido : null);
            if (nueva) { return { id: nueva.id, como: 'Por nombre (aún no tiene certificado)' }; }
            const suyo = nombrada && this.certificadoFamilia(nombrada);
            return { id: null, como: `El certificado ${cert} no está en esta póliza` + (suyo ? `: ${nombrada.nombre} tiene el ${suyo}` : '') };
        }
        const ids = new Set(familia.map((m) => m.id));
        const { mejor, empate } = this.mejorPersona(hallados.filter((h) => ids.has(h.m.id)));
        if (mejor) { return { id: mejor.m.id, como: 'Por certificado y nombre' }; }
        if (empate) { return { id: null, como: `Coincide con varias personas del certificado ${cert}` }; }
        // El nombre es de alguien con otro certificado, o el archivo de la aseguradora nombra a quien no está en la familia.
        if (general || /^\d+_(CERT|TARJ)_[^_]*[a-z]/i.test(nombreArchivo)) {
            return { id: null, como: `El nombre no es de nadie del certificado ${cert}` };
        }
        if (delContenido && ids.has(delContenido.id)) { return { id: delContenido.id, como: 'Por certificado y contenido' }; }
        const vigentes = familia.filter((m) => m.esTitular && m.activo);
        const titulares = vigentes.length ? vigentes : familia.filter((m) => m.esTitular);
        if (titulares.length === 1) { return { id: titulares[0].id, como: 'Por certificado (titular)' }; }
        return { id: null, como: titulares.length ? `Hay ${titulares.length} titulares con el certificado ${cert}` : `El certificado ${cert} no tiene titular en la póliza` };
    }
    // Sin ceros a la izquierda ni el sufijo del dependiente (102614-01).
    claveCertificado(v) { return this.fold(v).trim().split(/[-/]/)[0].replace(/^0+/, ''); }
    // Certificado de la persona o, si es dependiente sin certificado, el de su titular.
    certificadoFamilia(m) {
        const t = m.esTitular ? null : this.miembroPorId.get(m.titularId);
        return m.certificado || (t && t.certificado) || '';
    }
    // Certificado del documento: el que dice su contenido o, si no, el del nombre del archivo cuando tiene el largo de los de la
    // póliza o es el de alguien (otro número al inicio del nombre, como un folio, no cuenta).
    certificadoDocumento(nombreArchivo, contenido) {
        if (contenido && contenido.certificado) { return contenido.certificado; }
        const c = this.certificadoDeArchivo(nombreArchivo);
        if (!c) { return ''; }
        const { largos, personas } = this.certificadosPoliza;
        return largos.has(c.length) || personas.has(this.claveCertificado(c)) ? c : '';
    }
    get miembroPorId() { return this.memo('miembroPorId', [this.datos], () => new Map(this.miembros.map((m) => [m.id, m]))); }
    // Largos de los certificados y personas de cada uno (se arma una vez: se consulta por cada archivo).
    get certificadosPoliza() {
        return this.memo('certificadosPoliza', [this.datos], () => {
            const largos = new Set();
            const personas = new Map();
            this.miembros.forEach((m) => {
                const c = String(m.certificado || '').trim();
                const k = this.claveCertificado(c);
                if (/^\d{5,}$/.test(c)) { largos.add(c.length); }
                if (!k) { return; }
                if (!personas.has(k)) { personas.set(k, []); }
                personas.get(k).push(m);
            });
            return { largos, personas };
        });
    }
    // Otra póliza: la que dice el documento o la del nombre del archivo (con el mismo prefijo que esta: GMG-27890).
    otraPolizaDe(nombreArchivo, contenido) {
        const otra = this.otraPoliza(contenido);
        if (otra || !this.enPoliza) { return otra; }
        const esta = /^([a-z]{2,5})[-\s]?(\d{4,})$/.exec(this.fold(this.datos && this.datos.nombre).trim());
        if (!esta) { return ''; }
        const nums = [...this.fold(nombreArchivo).matchAll(new RegExp(`(?:^|[^a-z])${esta[1]}[-_\\s]?(\\d{4,})`, 'g'))].map((m) => m[1]);
        return nums.length && !nums.some((n) => n.replace(/^0+/, '') === esta[2].replace(/^0+/, '')) ? `${esta[1].toUpperCase()}-${nums[0]}` : '';
    }
    // Asignado a mano a alguien con otro certificado: se avisa.
    certificadoDistinto(f) {
        const m = this.enPoliza && f.registroId && !(f.contenido && f.contenido.listado) ? this.miembroPorId.get(f.registroId) : null;
        const cert = m ? this.certificadoDocumento(f.nombre, f.contenido) : '';
        const suyo = cert ? this.certificadoFamilia(m) : '';
        return suyo && this.claveCertificado(suyo) !== this.claveCertificado(cert) ? `El documento es del certificado ${cert} y esta persona tiene el ${suyo}.` : '';
    }
    mismaFamilia(a, b) {
        const ma = this.miembros.find((m) => m.id === a);
        const mb = this.miembros.find((m) => m.id === b);
        return !!ma && !!mb && this.familiaDe(ma) === this.familiaDe(mb);
    }
    // El documento dice otra póliza.
    otraPoliza(contenido) {
        if (!this.enPoliza) { return ''; }
        const limpio = (v) => this.fold(v).replace(/[^a-z0-9]/g, '');
        const suya = limpio(contenido && contenido.poliza);
        const esta = limpio(this.datos && this.datos.nombre);
        return suya && esta && !esta.includes(suya) && !suya.includes(esta) ? contenido.poliza : '';
    }
    claveNombre(v) { return this.fold(v).split(/[^a-z0-9]+/).filter((t) => t).sort().join(' '); }
    // Guarda la prima de los renglones del recibo que ya tienen su movimiento. Regresa sus nombres, o null si se canceló.
    async primasDelRecibo(listados) {
        const hechos = new Set();
        for (const l of listados) {
            const otra = this.otraPoliza(l);
            if (otra) {
                this.mostrarError({ message: `El recibo es de la póliza ${otra}, no de esta.` });
                return null;
            }
            const filas = l.filas.filter((f) => {
                const m = this.personaDeListado(f);
                return m && [m, ...(m.movimientos || [])].some((x) => x.movimientoId && x.tipoMovimiento === f.tipo);
            });
            if (!filas.length) { continue; }
            const total = filas.reduce((n, f) => n + (f.complemento || 0), 0);
            // eslint-disable-next-line no-await-in-loop
            const ok = await LightningConfirm.open({
                message: `${filas.length} de ${l.filas.length} asegurados del recibo ya tienen su movimiento: se guarda su prima (columna COMPLEM.), en total ${moneda(total)}. ¿Continuar?`,
                variant: 'header', label: 'Prima del movimiento', theme: 'info'
            });
            if (!ok) { return null; }
            // eslint-disable-next-line no-await-in-loop
            await this.aplicarListado({ ...l, filas });
            filas.forEach((f) => hechos.add(this.claveNombre(f.nombre)));
        }
        return hechos;
    }
    // Asegurado de cada renglón del listado: por su nombre (y certificado, si hay homónimos) o por su certificado.
    personaDeListado(f) {
        const clave = (v) => this.claveNombre(v);
        const num = (v) => String(v || '').replace(/^0+/, '');
        const iguales = this.miembros.filter((m) => clave(m.nombre) === clave(f.nombre));
        if (iguales.length === 1) { return iguales[0]; }
        const porCert = (iguales.length ? iguales : this.miembros.filter((m) => m.esTitular === (f.parentesco === 'Titular')))
            .filter((m) => m.certificado && num(m.certificado) === num(f.certificado));
        return porCert.length === 1 ? porCert[0] : null;
    }
    textoListado(contenido) {
        const l = contenido && contenido.listado;
        if (!l) { return ''; }
        const n = l.filas.filter((f) => this.personaDeListado(f)).length;
        return `${l.filas.length} ${l.filas.length === 1 ? 'asegurado' : 'asegurados'} (${n} en esta póliza) · prima ${moneda(l.total)}`;
    }
    // Guarda la prima (complemento) de cada movimiento del listado y el certificado de quien no lo tenía.
    async aplicarListado(listado) {
        if (!this.enPoliza || this.portal || this.otraPoliza(listado)) { return; }
        const filas = listado.filas.map((f) => ({ f, m: this.personaDeListado(f) })).filter((x) => x.m);
        if (!filas.length) { return; }
        await this.guardarCertificados(filas.filter((x) => !x.m.certificado).map((x) => ({ registroId: x.m.id, certificado: x.f.certificado })));
        try {
            const r = await guardarPrimas({ policyId: this._recordId, primasJson: JSON.stringify(filas.map((x) => ({
                registroId: x.m.id, nombre: x.f.nombre, tipo: x.f.tipo, fecha: x.f.fecha, prima: x.f.complemento }))) });
            if (r.guardadas) { this.toast('Prima del movimiento', `Se actualizó la prima de ${r.guardadas} ${r.guardadas === 1 ? 'registro' : 'registros'}.`, 'success'); }
            if (r.avisos.length) { this.toast('Prima del movimiento', r.avisos.join(' '), 'warning'); }
        } catch (err) {
            this.mostrarError(err);
        }
    }
    // Los cambios de cada archivo se juntan y la tabla se refresca cada REFRESCO_VARIOS ms: con miles de archivos,
    // redibujar todo con cada uno traba la pantalla.
    actualizarFila(key, cambios) {
        if (!this._cambiosFilas) { this._cambiosFilas = new Map(); }
        this._cambiosFilas.set(key, { ...(this._cambiosFilas.get(key) || {}), ...cambios });
        if (!this._refrescoFilas) {
            // eslint-disable-next-line @lwc/lwc/no-async-operation
            this._refrescoFilas = setTimeout(() => this.aplicarCambiosFilas(), REFRESCO_VARIOS);
        }
    }
    aplicarCambiosFilas() {
        clearTimeout(this._refrescoFilas);
        this._refrescoFilas = null;
        const cambios = this._cambiosFilas;
        this._cambiosFilas = null;
        if (!cambios || !cambios.size) { return; }
        this.varios = { ...this.varios, filas: this.varios.filas.map((f) => (cambios.has(f.key) ? { ...f, ...cambios.get(f.key) } : f)) };
    }
    // Fila con sus cambios aún sin refrescar en la tabla.
    filaVarios(key) {
        const f = this.varios.filas.find((x) => x.key === key);
        const c = this._cambiosFilas && this._cambiosFilas.get(key);
        return f && c ? { ...f, ...c } : f;
    }
    leerBase64(archivo) {
        return new Promise((resolve, reject) => {
            const r = new FileReader();
            r.onload = () => resolve(String(r.result).split(',')[1] || '');
            r.onerror = () => reject(new Error('No se pudo leer el archivo.'));
            r.readAsDataURL(archivo);
        });
    }
    get avanceVisibleVarios() { return this.subiendoVarios || !!this.varios.adjuntando; }
    get subiendoVarios() { return !!this.varios.preparando || this.varios.filas.some((f) => f.estado === 'pendiente' || f.estado === 'subiendo'); }
    get conteoVarios() {
        const n = { total: this.varios.filas.length, listos: 0, errores: 0 };
        this.varios.filas.forEach((f) => {
            if (f.estado === 'listo') { n.listos++; } else if (f.estado === 'error') { n.errores++; }
        });
        return n;
    }
    get textoSubiendo() {
        if (this.varios.preparando) { return this.varios.preparando; }
        const fmt = (x) => x.toLocaleString('es-MX');
        const a = this.varios.adjuntando;
        if (a) { return `Adjuntando a cada asegurado: ${fmt(a.hechos)} de ${fmt(a.total)}. No cierres esta ventana.`; }
        const n = this.conteoVarios;
        return `Leyendo y subiendo archivos: ${fmt(n.listos + n.errores)} de ${fmt(n.total)}`
            + (n.errores ? ` · ${fmt(n.errores)} con error` : '') + '. No cierres esta ventana.';
    }
    get avanceVarios() {
        const a = this.varios.adjuntando;
        if (a) { return a.total ? Math.round((a.hechos / a.total) * 100) : 0; }
        const n = this.conteoVarios;
        return n.total ? Math.round(((n.listos + n.errores) / n.total) * 100) : 0;
    }
    // Certificado que trae el nombre del archivo («0000092423_CERT_ALBERTOGOMEZRODRIGUEZ_GMG-24857_V1.pdf»): el número con
    // el que empieza o, si no, el único con el largo de los certificados de la póliza. Nunca el número de póliza ni una fecha.
    certificadoDeArchivo(nombreArchivo) {
        const base = String(nombreArchivo || '').replace(/\.[^.]+$/, '');
        const tokens = base.split(/[^A-Za-z0-9]+/).filter((t) => t);
        const poliza = new Set(this.fold((this.datos && this.datos.nombre) || '').split(/[^a-z0-9]+/));
        const fecha = (t) => /^(19|20)\d{2}(0[1-9]|1[0-2])([0-2]\d|3[01])$/.test(t) || /^([0-2]\d|3[01])(0[1-9]|1[0-2])(19|20)\d{2}$/.test(t);
        const valido = (t) => /^\d{4,12}$/.test(t) && !/^0+$/.test(t) && !poliza.has(t) && !fecha(t);
        if (tokens.length && valido(tokens[0]) && tokens[0].length >= 5) { return tokens[0]; }
        const { largos } = this.certificadosPoliza;
        const otros = [...new Set(tokens.filter((t) => valido(t) && largos.has(t.length)))];
        return otros.length === 1 ? otros[0] : '';
    }
    // Certificado nuevo para la persona: solo si aún no tiene y el documento lo trae (en su contenido o en su nombre).
    certificadoNuevo(registroId, nombreArchivo, contenido) {
        const m = registroId ? this.miembros.find((x) => x.id === registroId) : null;
        if (!m || m.certificado || (contenido && contenido.listado) || this.otraPolizaDe(nombreArchivo, contenido)) { return ''; }
        // El documento es de otra persona: no se toma su certificado.
        if (contenido && contenido.personaId && contenido.personaId !== registroId) { return ''; }
        return (contenido && contenido.certificado) || this.certificadoDeArchivo(nombreArchivo);
    }
    async guardarCertificados(lista) {
        if (!lista.length || this.portal) { return; }
        try {
            // Por lotes, como los archivos: con miles de registros una sola llamada pasaría el límite de CPU de Apex.
            const actualizados = [];
            const avisos = [];
            for (let i = 0; i < lista.length; i += LOTE_ADJUNTAR) {
                // eslint-disable-next-line no-await-in-loop
                const r = await completarCertificados({ recordId: this._recordId, certificadosJson: JSON.stringify(lista.slice(i, i + LOTE_ADJUNTAR)) });
                actualizados.push(...r.actualizados);
                avisos.push(...r.avisos);
            }
            if (actualizados.length) { this.toast('Certificado actualizado', actualizados.join(' · '), 'success'); }
            if (avisos.length) { this.toast('Certificado', avisos.join(' '), 'warning'); }
        } catch (err) {
            this.mostrarError(err);
        }
    }
    // Busca en el nombre del archivo el RFC, el nombre completo o el certificado de un asegurado.
    // Datos de cada persona ya normalizados, y sus nombres pegados (en todas sus rotaciones) para buscarlos de un golpe.
    get indicePersonas() {
        return this.memo('indicePersonas', [this.datos], () => {
            const ignorar = new Set(['de', 'del', 'la', 'las', 'los', 'y']);
            const pegados = new Map();
            let largo = 0;
            const personas = this.personasArchivo.map((m) => {
                const rfc = this.fold(m.rfc).replace(/[^a-z0-9]/g, '');
                const todas = this.fold(m.nombre).split(/[^a-z0-9]+/).filter((t) => t);
                const p = {
                    m,
                    rfc: rfc.length >= 10 ? rfc.substring(0, 10) : '',
                    partes: todas.filter((t) => t.length >= 3 && !ignorar.has(t)),
                    cert: this.fold(m.certificado).replace(/[^a-z0-9]/g, '')
                };
                if (todas.length >= 2) {
                    todas.forEach((x, i) => {
                        const k = [...todas.slice(i), ...todas.slice(0, i)].join('');
                        if (!pegados.has(k)) { pegados.set(k, []); }
                        pegados.get(k).push(p);
                        largo = Math.max(largo, k.length);
                    });
                }
                return p;
            });
            return { personas, pegados, largo };
        });
    }
    // Todos los pedazos de 10 caracteres (el largo con que se compara el RFC).
    trozos(texto, destino) {
        for (let i = 0; i + 10 <= texto.length; i++) { destino.add(texto.substring(i, i + 10)); }
        return destino;
    }
    // El nombre completo pegado, como lo mandan algunas aseguradoras (ALBERTOGOMEZRODRIGUEZ, o con los apellidos primero):
    // personas cuyo nombre sin espacios es una o varias palabras seguidas de tokens.
    pegadosEn(tokens, indice, destino) {
        for (let i = 0; i < tokens.length; i++) {
            let acc = '';
            for (let j = i; j < tokens.length; j++) {
                acc += tokens[j];
                if (acc.length > indice.largo) { break; }
                const ps = indice.pegados.get(acc);
                if (ps) { ps.forEach((p) => destino.add(p)); }
            }
        }
        return destino;
    }
    hallarPersonas(nombreArchivo) {
        const base = this.fold(String(nombreArchivo || '').replace(/\.[^.]+$/, ''));
        const tokens = base.split(/[^a-z0-9]+/).filter((t) => t);
        const set = new Set(tokens);
        const indice = this.indicePersonas;
        const rfcs = this.trozos(tokens.join(''), new Set());
        const conNombre = this.pegadosEn(tokens, indice, new Set());
        const hallados = [];
        indice.personas.forEach((p) => {
            const m = p.m;
            let puntos = 0;
            let como = '';
            if (p.rfc && rfcs.has(p.rfc)) {
                puntos = 100; como = 'Por RFC';
            } else {
                const iguales = p.partes.filter((t) => set.has(t)).length;
                if ((p.partes.length >= 2 && iguales === p.partes.length) || conNombre.has(p)) { puntos = 90; como = 'Por nombre'; }
                else if (iguales >= 2) { puntos = 60 + iguales; como = 'Por nombre (parcial)'; }
                const c = p.cert;
                if (c.length >= 3 && set.has(c)) {
                    if (puntos) { puntos += 5; } else { puntos = 70; como = 'Por certificado'; }
                }
            }
            // Prefiere a los vigentes sobre los dados de baja con el mismo puntaje.
            if (puntos && m.activo) { puntos += 0.5; }
            if (puntos) { hallados.push({ m, puntos, como }); }
        });
        return hallados;
    }
    detectarPersona(nombreArchivo) {
        const { mejor, empate } = this.mejorPersona(this.hallarPersonas(nombreArchivo));
        if (!mejor || empate) { return { id: null, como: empate ? 'Coincide con varias personas' : 'No detectado' }; }
        return { id: mejor.m.id, como: mejor.como };
    }
    get opcionesPersonas() {
        const ops = [{ label: '— Sin asignar (se queda en la póliza) —', value: '' }];
        [...this.personasArchivo]
            .sort((a, b) => String(a.nombre).localeCompare(String(b.nombre)))
            .forEach((m) => ops.push({
                label: `${m.nombre}${m.certificado ? ' (' + m.certificado + ')' : ''}${m.esTitular ? '' : ' · ' + (m.parentesco || 'dependiente') + (m.titularNombre ? ' de ' + m.titularNombre : '')}${m.activo ? '' : ' · baja'}`,
                value: m.id
            }));
        return ops;
    }
    asignarPersona(e) {
        const doc = e.target.dataset.id;
        const valor = e.detail.value || null;
        this.aplicarCambiosFilas();
        this.varios = {
            ...this.varios,
            filas: this.varios.filas.map((f) => (f.key === doc
                ? { ...f, registroId: valor, deteccion: valor ? 'Asignado a mano' : 'Sin asignar' } : f))
        };
    }
    // Tabla por páginas: miles de renglones con su lista de personas traban la pantalla.
    get paginasVarios() { return Math.max(1, Math.ceil(this.varios.filas.length / FILAS_PAGINA_VARIOS)); }
    get paginaVarios() { return Math.min(this.varios.pagina || 0, this.paginasVarios - 1); }
    get hayPaginasVarios() { return this.paginasVarios > 1; }
    get textoPaginaVarios() { return `Página ${this.paginaVarios + 1} de ${this.paginasVarios}`; }
    get sinAnteriorVarios() { return this.paginaVarios === 0; }
    get sinSiguienteVarios() { return this.paginaVarios >= this.paginasVarios - 1; }
    paginaAnteriorVarios() { this.varios = { ...this.varios, pagina: Math.max(0, this.paginaVarios - 1) }; }
    paginaSiguienteVarios() { this.varios = { ...this.varios, pagina: Math.min(this.paginasVarios - 1, this.paginaVarios + 1) }; }
    get variosFilas() {
        const desde = this.paginaVarios * FILAS_PAGINA_VARIOS;
        return this.varios.filas.slice(desde, desde + FILAS_PAGINA_VARIOS).map((f) => ({
            ...f,
            registroId: f.registroId || '',
            certificadoTxt: this.certificadoNuevo(f.registroId, f.nombre, f.contenido) ? `Certificado nuevo: ${this.certificadoNuevo(f.registroId, f.nombre, f.contenido)}` : '',
            listadoTxt: this.textoListado(f.contenido),
            otraPolizaTxt: this.otraPolizaDe(f.nombre, f.contenido) ? `El documento es de la póliza ${this.otraPolizaDe(f.nombre, f.contenido)}, no de esta.` : this.certificadoDistinto(f),
            claseDeteccion: f.registroId || (f.contenido && f.contenido.listado) ? (f.deteccion === 'Asignado a mano' ? 'tipo tipo-cambio' : 'tipo tipo-alta') : 'tipo tipo-baja',
            estadoTxt: { pendiente: 'En espera', subiendo: 'Subiendo…', listo: 'Subido', error: 'No se subió' }[f.estado] || '',
            claseEstado: f.estado === 'error' ? 'sub texto-error' : 'sub',
            conError: f.estado === 'error',
            claseFila: this.porRevisar(f) ? 'varios-revisar' : ''
        }));
    }
    // Sin persona (el listado del movimiento no la lleva), no se subió o es de otra póliza o de otro certificado. Mientras se lee y sube, todavía no.
    porRevisar(f) {
        if (f.estado === 'pendiente' || f.estado === 'subiendo') { return false; }
        return f.estado === 'error' || !!this.otraPolizaDe(f.nombre, f.contenido) || !!this.certificadoDistinto(f) || (!f.registroId && !(f.contenido && f.contenido.listado));
    }
    // Cuenta todas las páginas de la tabla, no solo la que se ve.
    get textoRevisarVarios() {
        if (this.subiendoVarios) { return ''; }
        const n = this.varios.filas.filter((f) => this.porRevisar(f)).length;
        if (!n) { return ''; }
        return (n === 1 ? '1 archivo por revisar' : `${n.toLocaleString('es-MX')} archivos por revisar`)
            + ': están marcados en rojo en la tabla, con el motivo en «Cómo se detectó» o debajo del nombre del archivo.';
    }
    get hayVarios() { return this.varios.filas.length > 0; }
    get totalAsignados() { return this.varios.filas.filter((f) => f.registroId && f.documentId).length; }
    get totalSubidos() { return this.varios.filas.filter((f) => f.documentId).length; }
    get textoVarios() { return `${this.varios.filas.length} archivo(s) · ${this.totalAsignados} con persona detectada o asignada`; }
    // Listados del movimiento ya subidos: se guardan sus primas al adjuntar.
    get listadosVarios() { return this.varios.filas.filter((f) => f.documentId && f.contenido && f.contenido.listado && !this.otraPoliza(f.contenido)).map((f) => f.contenido.listado); }
    get sinAsignados() { return (this.totalAsignados === 0 && !this.listadosVarios.length) || this.varios.cargando || this.subiendoVarios; }
    get textoAdjuntarVarios() {
        return this.totalAsignados || !this.listadosVarios.length ? `Adjuntar ${this.totalAsignados} archivo(s)` : 'Guardar la prima';
    }
    async adjuntarVarios() {
        const asignaciones = this.varios.filas.filter((f) => f.registroId && f.documentId)
            .map((f) => ({ documentId: f.documentId, registroId: f.registroId, movimiento: (f.contenido && f.contenido.movimiento) || null }));
        const listados = this.listadosVarios;
        if (!asignaciones.length && !listados.length) { return; }
        this.varios = { ...this.varios, cargando: true };
        try {
            // Registros sin certificado («ASIGNAR»): toman el que trae su documento (contenido o nombre).
            await this.guardarCertificados(this.varios.filas.filter((f) => f.registroId && f.documentId)
                .map((f) => ({ registroId: f.registroId, certificado: this.certificadoNuevo(f.registroId, f.nombre, f.contenido) })).filter((x) => x.certificado));
            // Por lotes: con miles de archivos una sola llamada pasa el límite de CPU de Apex. Si un lote falla, los ya
            // adjuntados salen de la lista y al volver a «Adjuntar» solo se mandan los que faltan.
            let n = 0;
            let hechosTotal = 0;
            // Un lote que pasa el límite de CPU de Apex (la carga del servidor varía) se reintenta en dos mitades, hasta
            // llegar a un archivo; cualquier otro error detiene el envío.
            const enviarLote = async (lote) => {
                try {
                    n += await asignarArchivos({ recordId: this._recordId, asignacionesJson: JSON.stringify(lote) });
                } catch (e) {
                    if (lote.length > 1 && /cpu|time limit/i.test(this.textoError(e))) {
                        const mitad = Math.ceil(lote.length / 2);
                        await enviarLote(lote.slice(0, mitad));
                        await enviarLote(lote.slice(mitad));
                        return;
                    }
                    throw e;
                }
                const hechos = new Set(lote.map((a) => a.documentId));
                hechosTotal += lote.length;
                this.varios = { ...this.varios, filas: this.varios.filas.filter((f) => !hechos.has(f.documentId)),
                    adjuntando: { hechos: hechosTotal, total: asignaciones.length } };
            };
            this.varios = { ...this.varios, adjuntando: { hechos: 0, total: asignaciones.length } };
            for (let i = 0; i < asignaciones.length; i += LOTE_ADJUNTAR) {
                // eslint-disable-next-line no-await-in-loop
                await enviarLote(asignaciones.slice(i, i + LOTE_ADJUNTAR));
            }
            this.varios = { ...this.varios, adjuntando: null };
            for (const l of listados) {
                // eslint-disable-next-line no-await-in-loop
                await this.aplicarListado(l);
            }
            const pendientes = this.totalSubidos;
            this.toast('Archivos', (n ? `${n} archivo(s) adjuntado(s) a cada asegurado.` : '')
                + (pendientes ? ` ${pendientes} sin asignar se quedaron en la póliza.` : ''), 'success');
            this.modal = null;
            this.varios = { filas: [], cargando: false };
            await this.cargar();
        } catch (err) {
            this.varios = { ...this.varios, cargando: false, adjuntando: null };
            this.mostrarError(err);
        }
    }

    get hoy() {
        const d = new Date();
        return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
    }
    // Fecha propuesta: hoy en un endoso; el inicio de la nueva vigencia (fin de la anterior) en la renovación.
    get fechaDefault() { return this.enOportunidad && this.datos.polizaAnteriorFin ? this.datos.polizaAnteriorFin : this.hoy; }
    get motivos() { return (this.datos && this.datos.motivos) || []; }
    get etiquetaFecha() {
        if (!this.enPoliza) { return 'Fecha (inicio de la renovación)'; }
        return this.portal ? 'Fecha de movimiento' : 'Fecha en que surte efecto';
    }

    abrirBaja(e) {
        const ids = e && e.target && e.target.dataset && e.target.dataset.id ? [e.target.dataset.id] : [...this.seleccion];
        if (!ids.length) { return; }
        const correos = {};
        ids.forEach((id) => {
            const m = this.miembros.find((x) => x.id === id);
            correos[id] = (m && m.correoPersonal) || '';
        });
        this.form = { ids, fecha: this.fechaDefault, motivo: '', endoso: '', comentario: '', correos, documentos: {}, solicitud: 'nueva' };
        // Los archivos (File) quedan fuera del estado reactivo; en el formulario solo va su nombre.
        this._documentosBaja = new Map();
        this.modal = 'baja';
    }
    // Correo personal de cada asegurado que se da de baja (los dependientes salen con su titular sin correo propio).
    get bajaCorreos() {
        const correos = this.form.correos || {};
        const documentos = this.form.documentos || {};
        return (this.form.ids || []).map((id) => {
            const m = this.miembros.find((x) => x.id === id) || {};
            return { id, etiqueta: `Correo personal de ${m.nombre || 'asegurado'}`, valor: correos[id] || '',
                corporativo: !m.esTitular && m.correoTitular ? `Sin correo propio, le llega a su titular: ${m.correoTitular}`
                    : (m.correo ? `Correo registrado: ${m.correo}` : 'No tiene correo registrado'),
                etiquetaDocumento: `Documento de baja de ${m.nombre || 'asegurado'} (opcional)`,
                documento: documentos[id] || '' };
        });
    }
    // Documento de baja (endoso o constancia): es lo único que se adjunta al correo de baja.
    handleDocumentoBaja(e) {
        const id = e.target.dataset.id;
        const f = e.target.files && e.target.files[0];
        e.target.value = null;
        if (!f) { return; }
        if (f.size > MAX_ARCHIVO_LOTE) {
            this.toast('Documento de baja', `${f.name} pesa más de 3 MB.`, 'warning');
            return;
        }
        this._documentosBaja.set(id, f);
        this.form = { ...this.form, documentos: { ...(this.form.documentos || {}), [id]: f.name } };
    }
    elegirDocumentoBaja(e) {
        const input = this.template.querySelector(`input.doc-baja-input[data-id="${e.target.dataset.id}"]`);
        if (input) { input.click(); }
    }
    handleCorreoPersonal(e) {
        this.form = { ...this.form, correos: { ...(this.form.correos || {}), [e.target.dataset.id]: (e.target.value || '').trim() } };
    }
    get bajaNombres() {
        const ids = new Set(this.form.ids || []);
        const titulares = new Set(this.miembros.filter((m) => ids.has(m.id) && m.esTitular).map((m) => m.id));
        return this.miembros
            .filter((m) => m.activo && (ids.has(m.id) || titulares.has(m.titularId)))
            .map((m) => ({ id: m.id, texto: m.nombre + (ids.has(m.id) ? '' : ` (dependiente de ${m.titularNombre})`) }));
    }
    get textoBaja() { return `Se darán de baja ${this.bajaNombres.length} asegurados. Los dependientes de un titular se dan de baja con él.`; }

    abrirAlta() {
        this.form = {
            tipo: 'titular', titularId: '', parentesco: 'Cónyuge', nombre: '', apellidos: '', fechaNacimiento: '', fechaAntiguedad: '', sexo: '',
            certificado: '', categoria: '', sumaAsegurada: null, prima: null, rfc: '', email: '', fecha: this.fechaDefault, endoso: '', solicitud: 'nueva'
        };
        this.modal = 'alta';
    }
    // La antigüedad reconocida la captura el ejecutivo.
    get conAntiguedad() { return this.enPoliza && this.interno; }
    get esAltaDependiente() { return this.form.tipo === 'dependiente'; }
    get opcionesTipoAlta() { return [{ label: 'Titular', value: 'titular' }, { label: 'Dependiente', value: 'dependiente' }]; }
    get opcionesTitulares() {
        return this.vigentes.filter((m) => m.esTitular)
            .map((m) => ({ label: `${m.nombre}${m.certificado ? ' · ' + m.certificado : ''}`, value: m.id }));
    }
    get opcionesParentesco() { return PARENTESCOS.map((p) => ({ label: p, value: p })); }
    get opcionesSexo() { return [{ label: 'Mujer', value: 'Mujer' }, { label: 'Hombre', value: 'Hombre' }]; }
    get listaCategorias() { return ((this.datos && this.datos.categorias) || []).join(', '); }
    get ayudaCategoria() { return this.listaCategorias ? `Existentes: ${this.listaCategorias}` : ''; }

    abrirCambio(e) {
        const m = this.miembros.find((x) => x.id === e.target.dataset.id);
        if (!m) { return; }
        // En Salesforce la edición corrige el dato; en el sitio, solo si el movimiento sigue Solicitado.
        const corrige = this.enPoliza && (this.interno || (!!m.movimientoId && this.seguimientoDe(m) === 'Solicitado'));
        this.form = {
            id: m.id, nombreActual: m.nombre, original: { ...m }, nombreCompleto: m.nombre, certificado: m.certificado || '',
            fechaNacimiento: m.fechaNacimiento || '', fechaAntiguedad: m.fechaAntiguedad || '', categoria: m.categoria || '', sumaAsegurada: m.sumaAsegurada, prima: m.prima,
            rfc: m.rfc || '', sexo: m.sexo || '', email: m.correo || '', fecha: this.fechaDefault, endoso: '', comentario: '', solicitud: corrige ? 'correccion' : 'nueva', corrige,
            movimientoId: m.movimientoId || null
        };
        this.modal = 'cambio';
    }

    get opcionesSolicitudCambio() {
        return (this.form.corrige ? [{ label: 'Solo corregir (sin movimiento nuevo)', value: 'correccion' }] : []).concat(this.opcionesSolicitud);
    }
    get registraCambio() { return this.form.solicitud !== 'correccion'; }

    handleForm(e) {
        const campo = e.target.dataset.campo;
        let v = e.detail && e.detail.value !== undefined ? e.detail.value : e.target.value;
        if (e.target.type === 'number') { v = v === '' || v === null || v === undefined ? null : Number(v); }
        this.form = { ...this.form, [campo]: v };
    }

    validarForm() {
        const campos = [...this.template.querySelectorAll('.modal-form lightning-input, .modal-form lightning-combobox, .modal-form lightning-textarea')];
        return campos.reduce((ok, c) => c.reportValidity() && ok, true);
    }

    async guardarBaja() {
        if (!this.validarForm()) { return; }
        const f = this.form;
        const enPoliza = this.enPoliza;
        const correos = f.correos || {};
        // El correo de baja no se envía aquí: queda pendiente y se envía después desde «Enviar correo».
        // El documento de baja es opcional y se guarda en el movimiento para adjuntarlo en ese envío.
        const docs = this._documentosBaja || new Map();
        const movs = f.ids.map((id) => ({
            tipo: 'baja', id, fecha: f.fecha, motivo: f.motivo || null, endoso: f.endoso, comentario: f.comentario,
            correoPersonal: enPoliza ? correos[id] || null : null
        }));
        const ok = await this.enviar(movs);
        if (!ok || !enPoliza || !docs.size) { return; }
        await this.subirDocumentosBaja(f.ids, docs);
    }
    // Guarda el documento de baja (si se adjuntó) en el movimiento de cada asegurado.
    async subirDocumentosBaja(ids, docs) {
        this.cargando = true;
        const errores = [];
        try {
            for (const id of ids) {
                const f = docs.get(id);
                if (!f) { continue; }
                try {
                    const base64 = await this.leerBase64(f);
                    await subirDocumentoBaja({ policyId: this._recordId, participanteId: id, nombre: f.name, base64 });
                } catch (err) {
                    errores.push(`${f.name}: ${this.textoError(err)}`);
                }
            }
            if (errores.length) {
                this.toast('Documento de baja', `La baja se aplicó, pero no se guardó el documento: ${errores.join(' · ')}`, 'warning');
            }
        } finally {
            this.cargando = false;
        }
    }

    async guardarAlta() {
        if (!this.validarForm()) { return; }
        const f = this.form;
        const dep = f.tipo === 'dependiente';
        const datos = {
            nombre: f.nombre, apellidos: f.apellidos, nombreCompleto: `${f.nombre || ''} ${f.apellidos || ''}`.trim(),
            fechaNacimiento: f.fechaNacimiento || null, fechaAntiguedad: f.fechaAntiguedad || null, sexo: f.sexo, parentesco: dep ? f.parentesco : 'Titular',
            certificado: f.certificado, categoria: f.categoria, sumaAsegurada: f.sumaAsegurada, prima: f.prima,
            rfc: f.rfc, email: f.email, fechaAlta: dep ? null : f.fecha
        };
        await this.enviar([{ tipo: 'alta', datos, titularId: dep ? f.titularId : null, fecha: f.fecha, endoso: f.endoso }]);
    }

    async guardarCambio() {
        if (!this.validarForm()) { return; }
        const f = this.form;
        const o = f.original;
        // Solo se mandan los datos que cambiaron.
        const datos = {};
        const distinto = (a, b) => (a === '' || a === undefined ? null : a) !== (b === '' || b === undefined ? null : b);
        if (distinto(f.nombreCompleto, o.nombre)) { datos.nombreCompleto = f.nombreCompleto; }
        if (distinto(f.certificado, o.certificado)) { datos.certificado = f.certificado; }
        if (distinto(f.fechaNacimiento, o.fechaNacimiento)) { datos.fechaNacimiento = f.fechaNacimiento; }
        if (f.fechaAntiguedad && distinto(f.fechaAntiguedad, o.fechaAntiguedad)) { datos.fechaAntiguedad = f.fechaAntiguedad; }
        if (distinto(f.categoria, o.categoria)) { datos.categoria = f.categoria; }
        if (distinto(f.sumaAsegurada, o.sumaAsegurada)) { datos.sumaAsegurada = f.sumaAsegurada; }
        if (distinto(f.prima, o.prima)) { datos.prima = f.prima; }
        if (distinto(f.rfc, o.rfc)) { datos.rfc = f.rfc; }
        if (distinto(f.sexo, o.sexo)) { datos.sexo = f.sexo; }
        if (this.enPoliza && f.email && distinto(f.email.trim().toLowerCase(), (o.correo || '').toLowerCase())) { datos.email = f.email.trim(); }
        if (!Object.keys(datos).length) {
            this.toast('Cambio', 'No modificaste ningún dato.', 'info');
            return;
        }
        const sinMovimiento = this.enPoliza && f.solicitud === 'correccion';
        await this.enviar([{ tipo: 'cambio', id: f.id, datos, fecha: f.fecha, endoso: f.endoso, comentario: f.comentario,
            sinMovimiento, movimientoId: sinMovimiento ? f.movimientoId : null }]);
    }

    // primasEndosos: prima de cada número de endoso que trae el archivo de la aseguradora (soporte de recibo de GMM).
    async enviar(movs, primasEndosos) {
        // Endoso de la aseguradora (prima y documento): solo en la póliza.
        const endoso = this.enPoliza ? this.template.querySelector('c-datos-endoso') : null;
        const prima = endoso ? endoso.prima : null;
        this.cargando = true;
        try {
            // Muchos movimientos (p. ej. un archivo con miles de altas) van en varias llamadas: una sola rebasaría los
            // límites de Apex. Con pocos es una sola llamada, como siempre.
            const r = await aplicarEnLotes(movs, (lote, o) => aplicarSitio({
                recordId: this._recordId,
                movimientosJson: this.enPoliza
                    ? JSON.stringify({ movimientos: lote, endoso: o.primaEndoso ? prima : null, endosos: primasEndosos || null,
                        solicitud: o.solicitud, solicitudNueva: o.solicitudNueva })
                    : JSON.stringify(lote)
            }), {
                solicitud: (this.vista === 'revision' ? this.comun.solicitud : this.form.solicitud) || 'nueva',
                alAvanzar: (n, total) => { this.avance = total > 1 ? `Aplicando lote ${n} de ${total}…` : ''; }
            });
            if (endoso && endoso.tieneArchivo && r.transaccionId) {
                try {
                    await endoso.subir(r.transaccionId);
                } catch (err) {
                    this.dispatchEvent(new ShowToastEvent({ title: 'Endoso', variant: 'warning',
                        message: 'Los movimientos se aplicaron, pero no se pudo adjuntar el documento del endoso. Adjúntalo en la transacción del endoso.' }));
                }
            }
            const partes = [];
            if (r.altas) { partes.push(`${r.altas} altas`); }
            if (r.bajas) { partes.push(`${r.bajas} bajas`); }
            if (r.cambios) { partes.push(`${r.cambios} cambios`); }
            this.toast('Movimientos', movs.every((x) => x.sinMovimiento) ? 'Datos corregidos, sin registrar un movimiento nuevo.' : (partes.length ? `Aplicados: ${partes.join(', ')}.` : 'No hubo cambios que aplicar.')
                + (r.endosos > 1 ? ` Quedaron en ${r.endosos} endosos de la póliza.` : (r.transaccionId ? ' Quedaron en el endoso de la póliza.' : ''))
                + (r.solicitud ? ` Solicitud ${r.solicitud}.` : '')
                + (r.correosOmitidos ? ` ${r.correosOmitidos} correos no se guardaron porque esos asegurados (dependientes) no tienen contacto.` : ''), 'success');
            this.cerrarModal();
            this.vista = 'lista';
            this.revision = null;
            await this.cargar();
            this.avisarCambio();
            if (this._endososDespues && this._endososDespues.length) {
                this._endososPendientes = this._endososDespues;
                this._endososDespues = null;
                this.vista = 'endosos';
            }
            return true;
        } catch (e) {
            this.mostrarError(e);
            // Parte de los lotes ya quedó aplicada: se muestra la lista con lo que sí se registró.
            if (e && e.aplicados) {
                this.cerrarModal();
                this.vista = 'lista';
                this.revision = null;
                await this.cargar();
                this.avisarCambio();
            }
            return false;
        } finally {
            this.cargando = false;
            this.avance = '';
        }
    }

    // ============================================================
    // Archivo de la aseguradora
    // ============================================================

    async handleLeido(e) {
        this.archivoNombre = e.detail.archivo;
        // PDF de endosos sin asegurados que venían junto con el archivo: se registran después de aplicar la revisión.
        this._endososDespues = (e.detail && e.detail.endosos) || [];
        // Soporte de recibo con número de endoso por renglón: cada movimiento va a su endoso, con su prima.
        this.primasArchivo = primasPorEndoso(e.detail.miembros);
        this.endososArchivo = [...new Set((e.detail.miembros || []).map((x) => (x.numeroEndoso ? String(x.numeroEndoso).trim() : '')).filter((x) => x))];
        // Recibo o listado de movimientos: a quien ya tiene su movimiento solo se le pone su prima (COMPLEM.); los demás se revisan.
        let yaRegistrados = new Set();
        if (this.enPoliza && this.interno && (e.detail.listados || []).length) {
            yaRegistrados = await this.primasDelRecibo(e.detail.listados);
            if (!yaRegistrados) { this.vista = 'lista'; return; }
            if (yaRegistrados.size >= (e.detail.miembros || []).length) {
                this.vista = 'lista';
                await this.cargar();
                return;
            }
        }
        const registrado = (nombre) => yaRegistrados.has(this.claveNombre(nombre));
        this.cargando = true;
        try {
            const r = await compararArchivoSitio({
                recordId: this._recordId,
                miembrosJson: JSON.stringify(e.detail.miembros),
                // Solo se muestra lo que el archivo trae: los asegurados que no vienen no se tocan (no se proponen como baja).
                censoCompleto: false
            });
            this.revision = {
                altas: r.altas.map((a) => ({ ...a, key: 'a' + a.ref, sel: true })),
                bajas: r.bajas.filter((b) => !b.faltante).map((b) => ({ ...b, key: 'b' + b.id, sel: true, motivo: '' })),
                cambios: r.cambios.filter((c) => !registrado(c.nombre)).map((c) => ({ ...c, key: 'c' + c.id, sel: true })),
                sinCambios: r.sinCambios,
                duplicados: (r.duplicados || []).filter((d) => !registrado(d.nombre)).map((d, i) => this.rechazo(d, i))
            };
            this.comun = { fecha: this.fechaDefault, endoso: '', motivo: '', comentario: '', solicitud: 'nueva' };
            this.vista = 'revision';
            // Personas que no están en la póliza y vienen sin certificado ni fecha de nacimiento: no se dan de alta.
            const sinId = r.sinIdentificar || [];
            if (sinId.length) {
                const nombres = sinId.slice(0, 5).map((x) => x.nombre).join(', ') + (sinId.length > 5 ? ` y ${sinId.length - 5} más` : '');
                this.dispatchEvent(new ShowToastEvent({ title: 'No encontrados en la póliza', variant: 'warning', mode: 'sticky',
                    message: `${sinId.length} personas del archivo no están en la póliza y no traen certificado ni fecha de nacimiento, por lo que no se darán de alta: ${nombres}.` }));
            }
            // Altas que no se proponen por su titular: dependiente sin titular en el archivo ni en la póliza, o un segundo
            // titular con el certificado de uno vigente.
            const sinTitular = r.sinTitular || [];
            if (sinTitular.length) {
                const detalle = sinTitular.slice(0, 5).map((x) => `${x.nombre}: ${x.motivo}`).join('; ') + (sinTitular.length > 5 ? `; y ${sinTitular.length - 5} más` : '');
                this.dispatchEvent(new ShowToastEvent({ title: 'Altas sin titular', variant: 'warning', mode: 'sticky',
                    message: `${sinTitular.length} ${sinTitular.length === 1 ? 'alta no se propone' : 'altas no se proponen'} por su titular: ${detalle}.` }));
            }
            // Correos de dependientes sin contacto: no hay dónde guardarlos y se omiten.
            if (r.correosOmitidos) {
                this.dispatchEvent(new ShowToastEvent({ title: 'Correos omitidos', variant: 'warning', mode: 'sticky',
                    message: `${r.correosOmitidos} correos del archivo no se actualizarán: son de asegurados sin contacto (dependientes).` }));
            }
            // Bajas del archivo de personas que no son asegurados: no se puede hacer nada con ellas, solo se avisa.
            const faltan = r.noEncontrados || [];
            if (faltan.length) {
                const nombres = faltan.slice(0, 5).map((x) => x.nombre).join(', ') + (faltan.length > 5 ? ` y ${faltan.length - 5} más` : '');
                const uno = faltan.length === 1;
                this.dispatchEvent(new ShowToastEvent({
                    title: uno ? 'Baja no aplicada' : 'Bajas no aplicadas',
                    message: (uno
                        ? `La baja de ${nombres} no corresponde a ningún asegurado registrado en la póliza, por lo que no será procesada. `
                        : `${faltan.length} bajas incluidas en el archivo no corresponden a asegurados registrados en la póliza, `
                            + `por lo que no serán procesadas: ${nombres}. `)
                        + 'Se recomienda validar la información con la aseguradora.',
                    variant: 'info', mode: 'sticky'
                }));
            }
        } catch (err) {
            this.mostrarError(err);
        } finally {
            this.cargando = false;
        }
    }

    // Alta rechazada: viene repetida en el archivo o la persona ya está asegurada. Se muestra con qué registro choca.
    rechazo(d, i) {
        const donde = this.enPoliza ? 'la póliza' : 'el censo';
        if (d.repetidoEnArchivo) {
            return { ...d, key: 'd' + i, filaTxt: d.fila ? `Registro ${d.fila}` : '—', motivo: 'Viene repetida en el archivo',
                existenteTxt: `Igual al registro ${d.filaOriginal} del archivo: se toma una sola vez.` };
        }
        const datos = [
            d.existente,
            d.parentesco,
            d.titularNombre ? `dependiente de ${d.titularNombre}` : null,
            d.certificado ? `certificado ${d.certificado}` : null,
            d.fechaNacimiento ? `nacimiento ${fechaVisible(d.fechaNacimiento)}` : null,
            d.categoria ? `categoría ${d.categoria}` : null,
            d.sumaAsegurada ? `suma asegurada ${moneda(d.sumaAsegurada)}` : null,
            d.fechaAlta ? `alta ${fechaVisible(d.fechaAlta)}` : null
        ].filter((x) => x);
        return {
            ...d, key: 'd' + i, filaTxt: d.fila ? `Registro ${d.fila}` : '—',
            motivo: `Ya está asegurada en ${donde}` + (d.conCambios ? ' (con datos distintos: ver Cambios)' : ''),
            existenteTxt: datos.join(' · ')
        };
    }

    get altasRev() {
        const cols = this.columnasAltas;
        return this.altasSinCambio.map((a) => ({
            ...a,
            esDependiente: a.titularId || a.titularRef !== undefined && a.titularRef !== null,
            fechaMovTxt: this.fechaMovTxt(a),
            celdas: cols.map((c) => ({ key: a.key + '-' + c.key, clase: c.clase, valor: c.valor(a) || '—' }))
        }));
    }
    get altasSinCambio() {
        // Las altas que el archivo marcó como cambio se muestran en la sección de cambios.
        return (this.revision ? this.revision.altas : []).filter((a) => !a.comoCambio);
    }
    // Columnas opcionales de las altas: solo las que el archivo trae en al menos un renglón.
    get columnasAltas() {
        const altas = this.altasSinCambio;
        // En el sitio la prima no se muestra.
        return COLUMNAS_ALTA
            .filter((c) => !(this.portal && c.key === 'prima') && altas.some((a) => c.valor(a)))
            .map((c) => ({ ...c, clase: c.num ? 'num' : '' }));
    }
    get bajasRev() {
        return (this.revision ? this.revision.bajas : []).map((b) => ({ ...b, fechaMovTxt: this.fechaMovTxt(b) }));
    }
    // Fecha del movimiento que trae el archivo (sin ella se usa la fecha general) y su número de endoso.
    fechaMovTxt(x) {
        const general = this.pideDatosArchivo ? 'General' : fechaVisible(this.comun && this.comun.fecha);
        return (x.fechaMovimiento ? fechaVisible(x.fechaMovimiento) : general) + (x.numeroEndoso ? ` · Endoso ${x.numeroEndoso}` : '');
    }
    get hayEndososArchivo() { return (this.endososArchivo || []).length > 0; }
    get textoEndososArchivo() {
        const l = this.endososArchivo || [];
        const lista = l.slice(0, 12).join(', ') + (l.length > 12 ? ` y ${l.length - 12} más` : '');
        return `El archivo trae ${l.length} ${l.length === 1 ? 'endoso' : 'endosos'} (${lista}): cada movimiento queda en su endoso, `
            + 'con la prima que trae el archivo. '
            + (!this.pideEndoso ? '' : (this.pideEndosoArchivo ? 'El número de endoso y la prima de abajo solo aplican' : 'La prima del endoso de abajo solo aplica')
                + ' a los movimientos sin número.');
    }
    get cambiosRev() {
        if (!this.revision) { return []; }
        // Cambios reales y altas que el archivo marcó como cambio (la persona no existía): todos se ven como CAMBIO.
        const lista = [
            ...this.revision.cambios.map((c) => ({ ...c, lista: 'cambios' })),
            ...this.revision.altas.filter((a) => a.comoCambio).map((a) => ({ ...a, lista: 'altas' }))
        ];
        return lista.map((c) => {
            const difs = (c.diferencias || []).map((d) => ({ campo: d.campo, antes: d.antes, despues: d.despues }));
            if (c.comoCambio) {
                // La persona no existe en la póliza: no hay dato anterior y se muestran todos los datos que trae el archivo.
                const ya = new Set(difs.map((d) => d.campo));
                COLUMNAS_ALTA.forEach((col) => {
                    const v = col.valor(c);
                    if (v && !ya.has(col.label)) { difs.push({ campo: col.label, despues: v }); }
                });
                difs.forEach((d) => { d.antes = 'Sin registro'; });
            }
            return {
                ...c,
                fechaMovTxt: this.fechaMovTxt(c),
                difs: difs.map((d, i) => ({ ...d, key: c.key + '-' + i })),
                sinDifs: !difs.length
            };
        });
    }
    get hayAltas() { return this.altasRev.length > 0; }
    get hayBajas() { return this.bajasRev.length > 0; }
    get hayCambios() { return this.cambiosRev.length > 0; }
    get sinDiferencias() { return !this.hayAltas && !this.hayBajas && !this.hayCambios; }
    get textoAltas() { return `Altas (${this.altasRev.length})`; }
    get textoBajas() { return `Bajas (${this.bajasRev.length})`; }
    get todasBajas() { return this.bajasRev.length > 0 && this.bajasRev.every((b) => b.sel); }
    get hayFaltantes() { return this.bajasRev.some((b) => b.faltante); }
    get textoFaltantes() {
        const n = this.bajasRev.filter((b) => b.faltante).length;
        return `${n} asegurados vigentes no vienen en el archivo. Están desmarcados: marca solo los que sí se dan de baja `
            + '(si el archivo es el censo completo, usa la casilla del encabezado para marcarlos todos).';
    }
    get textoCambios() { return `Cambios (${this.cambiosRev.length})`; }
    get duplicadosRev() { return this.revision ? this.revision.duplicados || [] : []; }
    get hayDuplicados() { return this.duplicadosRev.length > 0; }
    get textoDuplicados() {
        const n = this.duplicadosRev.length;
        return `Altas rechazadas (${n}): ya existen.`;
    }
    get textoSinCambios() { return `${this.revision ? this.revision.sinCambios : 0} asegurados del archivo ya existen igual y no se tocan.`; }
    get bajasSeleccionadas() { return this.bajasRev.some((b) => b.sel); }

    marcar(e) {
        const { lista, key } = e.target.dataset;
        const r = { ...this.revision };
        r[lista] = r[lista].map((x) => (x.key === key ? { ...x, sel: e.target.checked } : x));
        this.revision = r;
    }
    marcarTodos(e) {
        const { lista } = e.target.dataset;
        const r = { ...this.revision };
        const marcado = e.target.checked;
        if (lista === 'cambios') {
            r.cambios = r.cambios.map((x) => ({ ...x, sel: marcado }));
            r.altas = r.altas.map((x) => (x.comoCambio ? { ...x, sel: marcado } : x));
        } else if (lista === 'altas') {
            r.altas = r.altas.map((x) => (x.comoCambio ? x : { ...x, sel: marcado }));
        } else {
            r[lista] = r[lista].map((x) => ({ ...x, sel: marcado }));
        }
        this.revision = r;
    }
    motivoBaja(e) {
        const key = e.target.dataset.key;
        const r = { ...this.revision };
        r.bajas = r.bajas.map((x) => (x.key === key ? { ...x, motivo: e.detail.value } : x));
        this.revision = r;
    }
    handleComun(e) {
        this.comun = { ...this.comun, [e.target.dataset.campo]: e.detail.value };
    }

    async aplicarRevision() {
        if (!this.validarForm()) { return; }
        const c = this.comun;
        const movs = [];
        this.revision.bajas.filter((b) => b.sel).forEach((b) => {
            // El motivo es opcional.
            movs.push({ tipo: 'baja', id: b.id, fecha: b.fechaMovimiento || c.fecha, motivo: b.motivo || c.motivo || null,
                endoso: b.numeroEndoso || c.endoso, comentario: c.comentario, prima: b.primaMovimiento ?? null });
        });
        this.revision.cambios.filter((x) => x.sel).forEach((x) => {
            // Archivo de datos (correos, antigüedad, RFC...): en Salesforce solo se actualizan los datos, sin registrar un
            // movimiento. El renglón con número de endoso de la aseguradora sí es un movimiento (va a su endoso). En el
            // sitio sí queda la solicitud del cliente.
            const soloDatos = this.enPoliza && this.interno && !(x.numeroEndoso || c.endoso);
            movs.push({ tipo: 'cambio', id: x.id, datos: x.datos, fecha: x.fechaMovimiento || c.fecha, endoso: x.numeroEndoso || c.endoso, comentario: c.comentario,
                sinMovimiento: soloDatos, movimientoId: null });
        });
        // Altas: titulares primero; el dependiente apunta a la posición del alta de su titular.
        const altas = this.revision.altas.filter((a) => a.sel);
        const posicion = new Map();
        let omitidos = 0;
        altas.filter((a) => !a.titularId && (a.titularRef === undefined || a.titularRef === null)).forEach((a) => {
            posicion.set(a.ref, movs.length);
            movs.push({ tipo: 'alta', datos: a.datos, fecha: a.fechaMovimiento || c.fecha, endoso: a.numeroEndoso || c.endoso, comentario: c.comentario,
                comoCambio: a.comoCambio === true });
        });
        altas.filter((a) => a.titularId || (a.titularRef !== undefined && a.titularRef !== null)).forEach((a) => {
            const ref = a.titularId ? null : posicion.get(a.titularRef);
            if (!a.titularId && ref === undefined) { omitidos++; return; }
            movs.push({ tipo: 'alta', datos: a.datos, titularId: a.titularId || null, titularRef: a.titularId ? null : ref,
                fecha: a.fechaMovimiento || c.fecha, endoso: a.numeroEndoso || c.endoso, comentario: c.comentario, comoCambio: a.comoCambio === true });
        });
        if (!movs.length) {
            this.toast('Movimientos', 'No seleccionaste ningún movimiento.', 'info');
            return;
        }
        if (omitidos) {
            const ok = await LightningConfirm.open({
                message: `${omitidos} dependientes no se aplicarán porque su titular no está seleccionado. ¿Continuar?`,
                variant: 'header', label: 'Altas de dependientes', theme: 'warning'
            });
            if (!ok) { return; }
        }
        await this.enviar(movs, this.primasArchivo);
    }

    // ============================================================
    // Historial
    // ============================================================
    get historialCompleto() {
        return ((this.datos && this.datos.movimientos) || []).map((m) => ({
            ...m,
            fechaTxt: fechaVisible(m.fecha),
            claseTipo: 'tipo tipo-' + (m.tipo || '').toLowerCase(),
            detalleTxt: [m.motivo, m.detalle, m.comentario].filter((x) => x).join(' · ')
        }));
    }
    // Buscador del historial: folio, tipo, fecha, asegurado, certificado, endoso, detalle o usuario.
    get historial() {
        const q = this.fold(this.busquedaHistorial);
        if (!q) { return this.historialCompleto; }
        return this.historialCompleto.filter((h) => this.fold([h.nombre, h.tipo, h.fechaTxt, h.asegurado, h.certificado, h.endoso,
            h.detalleTxt, h.usuario].filter((x) => x).join(' ')).includes(q));
    }
    handleBusquedaHistorial(e) { this.busquedaHistorial = e.target.value || ''; }
    get sinHistorial() { return this.historialCompleto.length === 0; }
    get sinResultadosHistorial() { return !this.sinHistorial && this.historial.length === 0; }
    get textoResultadosHistorial() {
        return this.busquedaHistorial ? `${this.historial.length} de ${this.historialCompleto.length} movimientos` : '';
    }

    // ============================================================
    // Excel por fecha de movimiento
    // ============================================================
    get enModalExcel() { return this.modal === 'excel'; }
    // Solicitudes (folio) que tienen registros, la más reciente primero, con cuántos registros tiene cada una.
    abrirExcel() {
        const porFolio = new Map();
        const folios = this.infoSolicitudes;
        this.miembros.flatMap((r) => {
            const movs = this.movimientosDe(r).filter((x) => folios.has(x.solicitud));
            return movs.length ? movs : [{ ...r, solicitud: '' }];
        }).forEach((r) => {
            const folio = r.solicitud || '';
            const fecha = r.fechaMovimiento ? String(r.fechaMovimiento).substring(0, 10) : '';
            const s = porFolio.get(folio) || { n: 0, fecha: '' };
            s.n += 1;
            if (fecha > s.fecha) { s.fecha = fecha; }
            porFolio.set(folio, s);
        });
        this.solicitudesExcel = [...porFolio.entries()]
            .sort((a, b) => {
                if (!a[0] !== !b[0]) { return a[0] ? -1 : 1; }          // "Sin solicitud" al final
                return b[0].localeCompare(a[0], 'es', { numeric: true });  // folio más reciente primero
            })
            .map(([folio, s]) => ({
                key: folio || 'sin-solicitud',
                folio,
                sel: false,
                titulo: folio || 'Sin solicitud',
                detalle: `${s.n} ${s.n === 1 ? 'registro' : 'registros'}${s.fecha ? ' · último movimiento ' + fechaVisible(s.fecha) : ''}`
            }));
        if (this.solicitudesExcel.length === 1) { this.solicitudesExcel[0].sel = true; }
        this.modal = 'excel';
    }
    elegirSolicitudExcel(e) {
        const key = e.target.dataset.key;
        this.solicitudesExcel = this.solicitudesExcel.map((s) => ({ ...s, sel: s.key === key }));
    }
    get sinSolicitudElegida() { return !this.solicitudesExcel.some((s) => s.sel); }
    get sinSolicitudesExcel() { return this.solicitudesExcel.length === 0; }
    generarExcel() {
        const elegida = this.solicitudesExcel.find((s) => s.sel);
        if (!elegida) { return; }
        const registros = this.registrosDe(elegida.folio);
        this.excelDe(registros, elegida.folio || 'sin_solicitud');
        this.cerrarModal();
    }
    // Excel solo con los registros de una solicitud (el que se envía a la aseguradora): desde el encabezado de la
    // solicitud en la tabla o desde las solicitudes del sitio.
    handleExcelSolicitud(e) {
        const folio = (e.detail && e.detail.folio) || (e.currentTarget && e.currentTarget.dataset.folio);
        const registros = this.registrosDe(folio);
        if (!registros.length) {
            this.toast('Excel', `La solicitud ${folio} no tiene registros.`, 'info');
            return;
        }
        this.excelDe(registros, folio);
    }
    excelDe(registros, sufijo) {
        // Formato de la solicitud de movimientos a la aseguradora, solo con los registros que se solicitan: el dependiente va en
        // las columnas de su titular si el titular se pide con el mismo tipo de movimiento; si no, en su propio renglón.
        const tipoDe = (r) => r.tipoMovimiento || (r.activo ? 'Alta' : 'Baja');
        const grupos = [];
        const porTitular = new Map();
        registros.forEach((r) => {
            if (!r.esTitular && registros.some((t) => t.esTitular && t.id === r.titularId && tipoDe(t) === tipoDe(r))) { return; }
            const g = { titular: r, enMovimiento: [r], dependientes: [] };
            grupos.push(g);
            if (r.esTitular) { porTitular.set(`${r.id}|${tipoDe(r)}`, g); }
        });
        registros.filter((r) => !r.esTitular).forEach((r) => {
            const g = porTitular.get(`${r.titularId}|${tipoDe(r)}`);
            if (g) { g.enMovimiento.push(r); g.dependientes.push(r); }
        });
        // Solo las columnas de los dependientes que hay (ninguna si no hay); en GMM no aplica el porcentaje.
        const numDep = Math.max(0, ...grupos.map((g) => g.dependientes.length));
        const conPorcentaje = !this.esGmm;
        const columnas = ['Nombre', 'Apellido Paterno del Asegurado', 'Apellido Materno del Asegurado',
            'Fecha de nacimiento', 'Sexo', 'Tipo de petición', 'Fecha de petición', 'Poliza', 'Categorias',
            'Certificado', 'Parentesco'];
        for (let i = 1; i <= numDep; i++) {
            columnas.push('Nombre(s)', 'Apellido paterno', 'Apellido materno', 'Fecha de Nacimiento', 'Parentesco', `Sexo Dependiente ${i}`);
            if (conPorcentaje) { columnas.push('Porcentaje'); }
        }
        columnas.push('Descripción', 'Correo electrónico');
        const poliza = (this.datos && this.datos.nombre) || '';
        const filas = grupos.map((g) => {
            const t = g.titular;
            const n = this.partesNombre(t);
            const fila = [n.nombres, n.paterno, n.materno, fechaVisible(t.fechaNacimiento), this.sexoExcel(t),
                tipoDe(t), fechaVisible(t.fechaMovimiento), poliza,
                t.categoria || '', t.certificado || POR_ASIGNAR, t.esTitular ? '01 Titular' : (t.parentesco || 'Dependiente')];
            for (let i = 0; i < numDep; i++) {
                const d = g.dependientes[i];
                if (d) {
                    const nd = this.partesNombre(d);
                    fila.push(nd.nombres, nd.paterno, nd.materno, fechaVisible(d.fechaNacimiento), d.parentesco || '', this.sexoExcel(d));
                } else {
                    fila.push('', '', '', '', '', '');
                }
                if (conPorcentaje) { fila.push(0); }
            }
            const motivos = g.enMovimiento.map((r) => ({ r, d: this.descripcionExcel(r) })).filter((x) => x.d)
                .map((x) => (x.r.id === t.id ? x.d : `${x.r.nombre}: ${x.d}`));
            fila.push(motivos.join(' | '), this.correoDe(t) || '');
            return fila;
        });
        descargarExcel(`Asegurados_${String(poliza).replace(/[^A-Za-z0-9-]+/g, '_')}_${sufijo}`, 'Asegurados', columnas, filas);
    }
    // Descripción del Excel a la aseguradora: el motivo de la baja o, en un cambio, lo que se cambió.
    descripcionExcel(r) {
        if (r.motivoBaja) { return r.motivoBaja; }
        if (r.tipoMovimiento !== 'Cambio' || !r.detalleMovimiento) { return ''; }
        return String(r.detalleMovimiento).split(/\r?\n/).map((x) => x.trim()).filter((x) => x).join(' · ');
    }
    // Nombre(s) y apellidos por separado: los del contacto; si no hay, del nombre completo (los dos últimos son los apellidos).
    partesNombre(r) {
        if (r.nombres || r.apellidoPaterno) {
            return { nombres: r.nombres || '', paterno: r.apellidoPaterno || '', materno: r.apellidoMaterno || '' };
        }
        const p = String(r.nombre || '').trim().split(/\s+/).filter((x) => x);
        if (p.length >= 3) { return { nombres: p.slice(0, -2).join(' '), paterno: p[p.length - 2], materno: p[p.length - 1] }; }
        if (p.length === 2) { return { nombres: p[0], paterno: p[1], materno: '' }; }
        return { nombres: p.join(' '), paterno: '', materno: '' };
    }
    sexoExcel(r) {
        const s = this.fold(r.sexo || r.sexoContacto);
        if (!s) { return ''; }
        if (s.startsWith('f') || s.startsWith('mujer')) { return 'Femenino'; }
        if (s.startsWith('mas') || s.startsWith('h') || s === 'm') { return 'Masculino'; }
        return r.sexo || r.sexoContacto;
    }
    fechaHoraTxt(v) {
        if (!v) { return ''; }
        const d = new Date(v);
        return isNaN(d) ? '' : d.toLocaleString('es-MX', { day: '2-digit', month: '2-digit', year: 'numeric', hour: '2-digit', minute: '2-digit' });
    }

    // ============================================================
    // Utilidades
    // ============================================================
    avisarCambio() {
        this.dispatchEvent(new CustomEvent('movimientos', { detail: { total: this.totalVigentes } }));
    }
    fold(v) {
        return String(v || '').normalize('NFD').replace(/[̀-ͯ]/g, '').toLowerCase().trim();
    }
    mostrarError(e) {
        const msg = avisoParcial(e, (e && e.body && e.body.message) || (e && e.message) || 'Ocurrió un error inesperado.');
        this.errorMensaje = msg;
        this.dispatchEvent(new ShowToastEvent({ title: 'Asegurados', message: msg, variant: 'error' }));
    }
    toast(title, message, variant) {
        this.errorMensaje = '';
        this.dispatchEvent(new ShowToastEvent({ title, message, variant }));
    }

    // Abre la ventana con las otras pólizas (de cualquier aseguradora) donde ya existe el registro.
    verOtrasPolizas(e) {
        const { id, titulo } = e.currentTarget.dataset;
        const v = this.template.querySelector('c-otras-polizas');
        if (v && id) { v.abrir(id, this._recordId, titulo); }
    }
}
