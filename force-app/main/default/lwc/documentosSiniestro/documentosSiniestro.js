// documentosSiniestro/documentosSiniestro.js
// Documentos de Nuevo siniestro: el ejecutivo sube lo que entregó el cliente (informe médico, aviso de accidente,
// facturas en PDF y XML, estudios, recetas…) y «Leer documentos» saca su texto en el navegador (pdf.js; de una
// factura XML CFDI, emisor, fecha, total y UUID) y lo manda a la IA (SiniestroDocumentos.leerDocumentos, plantilla
// Extractor_Siniestro). Avisa con «leidos» los datos encontrados para llenar la captura y el tipo de cada documento.
// Las imágenes y los PDF escaneados no se leen, pero se adjuntan igual. Al registrar, c-nuevo-siniestro toma los
// archivos (archivosParaAdjuntar) y los tipos entregados (tiposEntregados) para la documentación de la solicitud.
import { LightningElement, api, wire } from 'lwc';
import { paginasPdf, fold } from 'c/lectorArchivos';
import tiposDocumento from '@salesforce/apex/SiniestrosController.tiposDocumento';
import leerDocumentos from '@salesforce/apex/SiniestroDocumentos.leerDocumentos';
import facturasRegistradas from '@salesforce/apex/SiniestroDocumentos.facturasRegistradas';

// Texto que se manda a la IA: por archivo y en total.
const MAX_POR_ARCHIVO = 15000;
const MAX_TEXTO = 60000;
const EXT_PDF = /\.pdf$/i;
const EXT_XML = /\.xml$/i;
const EXT_IMAGEN = /\.(jpe?g|png|gif|bmp|heic|webp|tiff?)$/i;
const FAMILIAS = { personas: 'personas (gastos médicos, vida, accidentes personales)', autos: 'autos', danos: 'daños' };

// CLABE válida: 18 dígitos y su dígito de control (pesos 3, 7 y 1).
const clabeValida = (c) => {
    if (!/^[0-9]{18}$/.test(c || '')) { return false; }
    let suma = 0;
    for (let i = 0; i < 17; i++) { suma += (Number(c[i]) * [3, 7, 1][i % 3]) % 10; }
    return (10 - (suma % 10)) % 10 === Number(c[17]);
};
// CLABE escrita en el texto (puede venir con espacios o guiones entre dígitos: «0 1 2 5 8 0 …»): 18 dígitos con su
// dígito de control correcto, de preferencia los que siguen a la palabra CLABE. Más segura que la que transcribe la IA.
const clabeDelTexto = (texto) => {
    // Sin folios fiscales (UUID): sus bloques de dígitos con guiones pueden parecer una CLABE.
    const t = String(texto || '').replace(/[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}/gi, ' ');
    const re = /\d(?:[\s-]{0,2}\d){17}/g;
    const candidatos = [];
    let m = re.exec(t);
    while (m) {
        const digitos = m[0].replace(/\D/g, '');
        if (clabeValida(digitos) && !/^(\d)\1{17}$/.test(digitos)) { candidatos.push({ pos: m.index, digitos }); }
        re.lastIndex = m.index + 1;
        m = re.exec(t);
    }
    if (!candidatos.length) { return null; }
    const minus = t.toLowerCase();
    let k = minus.indexOf('clabe');
    while (k >= 0) {
        const pos = k;
        const cerca = candidatos.find((c) => c.pos >= pos && c.pos - pos < 120);
        if (cerca) { return cerca.digitos; }
        k = minus.indexOf('clabe', k + 1);
    }
    return candidatos[0].digitos;
};

// Folio fiscal (UUID) de una factura, como viene en el XML o impreso en el PDF.
const UUID = /[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}/i;
const extension = (n) => (String(n).match(/\.([^.]+)$/) || ['', ''])[1].toLowerCase();

let siguiente = 0;
const tamanoTxt = (n) => (n >= 1024 * 1024 ? `${(n / 1024 / 1024).toFixed(1)} MB` : `${Math.max(1, Math.round(n / 1024))} KB`);
const moneda = (n) => Number(n).toLocaleString('es-MX', { style: 'currency', currency: 'MXN' });

export default class DocumentosSiniestro extends LightningElement {
    @api familia = 'personas';
    // Valores válidos de la captura (tipo de registro del siniestro): la IA responde con ellos.
    @api tiposSiniestro = [];
    // «nuevo» (Nuevo siniestro) o «siniestro» (ficha de un siniestro ya registrado).
    @api modo = 'nuevo';
    @api causas = [];

    archivos = [];
    tipos = [];
    puedeTipos = false;
    leyendo = false;
    arrastrando = false;
    // Facturas que ya se registraron en otro siniestro o que vienen dos veces en esta carga.
    repetidas = [];
    progreso = '';
    error = '';

    @wire(tiposDocumento)
    cargarTipos({ data }) {
        if (!data) { return; }
        this.puedeTipos = data.puede === true;
        this.tipos = (data.tipos || []).map((t) => ({ label: t.label, value: t.value }));
        // Las facturas XML que ya estaban quedan con su tipo.
        this.archivos = this.archivos.map((a) => (a.cfdi && !a.tipoDocumentoId ? { ...a, tipoDocumentoId: this.tipoFacturas } : a));
    }

    get hayArchivos() { return this.archivos.length > 0; }
    get avisoRepetidas() {
        return this.repetidas.length
            ? `Facturas repetidas (no se pueden reclamar dos veces; quítalas para registrar): ${this.repetidas.join('; ')}.` : '';
    }
    get opcionesTipo() { return [{ label: 'Sin tipo', value: '' }].concat(this.tipos); }
    get tipoFacturas() {
        const t = this.tipos.find((x) => fold(x.label) === 'facturas');
        return t ? t.value : '';
    }
    get textoBoton() { return this.archivos.some((a) => a.texto !== null) ? 'Volver a leer' : 'Leer documentos'; }

    handleArchivos(e) { this.agregar((e.detail && e.detail.files) || []); }
    // Zona para soltar archivos.
    handleArrastre(e) { e.preventDefault(); this.arrastrando = true; }
    handleSalir(e) { if (!e.currentTarget.contains(e.relatedTarget)) { this.arrastrando = false; } }
    handleSoltar(e) {
        e.preventDefault();
        this.arrastrando = false;
        this.agregar((e.dataTransfer && e.dataTransfer.files) || []);
    }
    get claseZona() { return this.arrastrando ? 'zona activa' : 'zona'; }
    // Agrega archivos a la lista (el mismo archivo, por nombre y tamaño, no se repite).
    agregar(files) {
        const nuevos = [...files].filter((f) => !this.archivos.some((a) => a.nombre === f.name && a.tamano === f.size));
        this.archivos = this.archivos.concat(nuevos.map((f) => this.nuevoArchivo(f)));
        this.error = '';
    }
    get textoAyuda() {
        return this.modo === 'siniestro'
            ? 'Sube lo que entregó el cliente y pulsa «Leer documentos»: se proponen los datos para actualizar el siniestro. Al guardar, se adjuntan al siniestro y a la solicitud de pago que elijas.'
            : 'Sube lo que entregó el cliente (informe médico, aviso, facturas en PDF y XML, estudios, recetas…) y pulsa «Leer documentos» para llenar la captura. Al registrar el siniestro se adjuntan a él y a su solicitud de pago.';
    }
    // Vacía la lista (después de guardar los archivos).
    @api
    limpiar() {
        this.archivos = [];
        this.repetidas = [];
        this.progreso = '';
        this.error = '';
    }
    nuevoArchivo(f) {
        const imagen = EXT_IMAGEN.test(f.name) || (f.type || '').startsWith('image/');
        return {
            key: `doc-${++siguiente}`, file: f, nombre: f.name, tamano: f.size, tamanoTxt: tamanoTxt(f.size),
            tipoDocumentoId: '', texto: null, cfdi: null,
            estado: imagen ? 'Imagen: no se lee, se adjunta' : 'Por leer', claseEstado: imagen ? 'estado aviso' : 'estado'
        };
    }
    handleQuitar(e) {
        const k = e.currentTarget.dataset.key;
        this.archivos = this.archivos.filter((a) => a.key !== k);
        this.repetidas = this.repetidas.filter((x) => this.archivos.some((a) => x.startsWith(`${a.nombre}:`)));
    }
    handleTipo(e) {
        const k = e.target.dataset.key;
        const v = e.detail.value || '';
        this.archivos = this.archivos.map((a) => (a.key === k ? { ...a, tipoDocumentoId: v } : a));
    }

    // ===== Lectura =====
    async leer() {
        this.error = '';
        this.leyendo = true;
        try {
            const partes = [];
            const leidos = [];
            for (const a of this.archivos) {
                // eslint-disable-next-line no-await-in-loop
                const x = a.texto === null ? { ...a, ...(await this.leerArchivo(a)) } : a;
                leidos.push(x);
                if (x.texto) { partes.push(`=== ARCHIVO: ${x.nombre} ===\n${x.texto.slice(0, MAX_POR_ARCHIVO)}`); }
            }
            this.archivos = leidos;
            if (!partes.length) {
                this.error = 'No se pudo leer texto de los documentos (¿son imágenes o PDF escaneados?). Llena la captura a mano; los archivos se adjuntan igual al registrar.';
                return;
            }
            this.progreso = 'La IA está leyendo los documentos…';
            const texto = (this.encabezado() + partes.join('\n')).slice(0, MAX_TEXTO);
            const datos = JSON.parse(await leerDocumentos({ texto }) || '{}');
            this.aplicarTipos(datos.documentos);
            await this.revisarFacturas();
            const facturas = this.archivos.filter((a) => a.cfdi && a.cfdi.total !== null);
            const montoFacturas = facturas.length ? Math.round(facturas.reduce((s, a) => s + a.cfdi.total, 0) * 100) / 100 : null;
            const clabeTexto = clabeDelTexto(partes.join('\n'));
            this.dispatchEvent(new CustomEvent('leidos', { detail: { datos, montoFacturas, clabeTexto, tiposDocumento: this.tiposEntregados() } }));
            this.progreso = 'Listo: revisa los datos que se llenaron.';
        } catch (e) {
            this.progreso = '';
            this.error = (e && e.body && e.body.message) || (e && e.message) || 'No se pudieron leer los documentos.';
        } finally {
            this.leyendo = false;
        }
    }

    // Texto de un archivo: PDF con pdf.js, factura XML CFDI resumida (otro XML tal cual) e imágenes sin texto.
    async leerArchivo(a) {
        try {
            if (EXT_PDF.test(a.nombre) || a.file.type === 'application/pdf') {
                const paginas = await paginasPdf(this, a.file, (m) => { this.progreso = `${a.nombre}: ${m}`; });
                const texto = paginas.join('\n').trim();
                const uuid = (texto.match(UUID) || [null])[0];
                return texto.length > 20
                    ? { texto, uuid: uuid ? uuid.toUpperCase() : null, estado: `Leído (${paginas.length} pág.)`, claseEstado: 'estado ok' }
                    : { texto: '', estado: 'Sin texto (¿escaneado?): se adjunta', claseEstado: 'estado aviso' };
            }
            if (EXT_XML.test(a.nombre) || /xml/.test(a.file.type || '')) {
                const crudo = await a.file.text();
                const cfdi = this.leerCfdi(crudo);
                if (cfdi) {
                    return { texto: cfdi.texto, cfdi, uuid: cfdi.uuid, tipoDocumentoId: a.tipoDocumentoId || this.tipoFacturas,
                        estado: cfdi.total !== null ? `Factura XML: ${moneda(cfdi.total)}` : 'Factura XML', claseEstado: 'estado ok' };
                }
                return { texto: crudo.replace(/<[^>]+>/g, ' ').replace(/\s+/g, ' ').trim(), estado: 'Leído', claseEstado: 'estado ok' };
            }
            return { texto: '', estado: 'Imagen: no se lee, se adjunta', claseEstado: 'estado aviso' };
        } catch (e) {
            return { texto: '', estado: 'No se pudo leer: se adjunta', claseEstado: 'estado aviso' };
        }
    }

    // Factura electrónica (CFDI 3.3 o 4.0): emisor, receptor, fecha, folio, total, UUID y conceptos.
    leerCfdi(crudo) {
        const doc = new DOMParser().parseFromString(crudo, 'application/xml');
        const raiz = doc.documentElement;
        if (!raiz || raiz.localName !== 'Comprobante') { return null; }
        const uno = (nombre) => doc.getElementsByTagNameNS('*', nombre)[0];
        const attr = (el, n) => (el ? el.getAttribute(n) || '' : '');
        const emisor = uno('Emisor');
        const receptor = uno('Receptor');
        const timbre = uno('TimbreFiscalDigital');
        const conceptos = [...doc.getElementsByTagNameNS('*', 'Concepto')].slice(0, 15)
            .map((c) => `${attr(c, 'Descripcion')} (${attr(c, 'Importe')})`);
        const total = Number(attr(raiz, 'Total'));
        const texto = [
            'FACTURA ELECTRÓNICA CFDI (XML)',
            `Emisor: ${attr(emisor, 'Nombre')} RFC ${attr(emisor, 'Rfc')}`,
            `Receptor: ${attr(receptor, 'Nombre')} RFC ${attr(receptor, 'Rfc')}`,
            `Fecha: ${attr(raiz, 'Fecha')}  Serie y folio: ${attr(raiz, 'Serie')} ${attr(raiz, 'Folio')}`,
            `Subtotal: ${attr(raiz, 'SubTotal')}  Total: ${attr(raiz, 'Total')} ${attr(raiz, 'Moneda')}`,
            `UUID: ${attr(timbre, 'UUID')}`,
            `Conceptos: ${conceptos.join('; ')}`
        ].join('\n');
        const uuid = attr(timbre, 'UUID');
        return { texto, total: isNaN(total) ? null : total, uuid: UUID.test(uuid) ? uuid.toUpperCase() : null };
    }

    // Lo que la IA necesita saber antes de los documentos: la familia y los valores válidos.
    encabezado() {
        const lista = (l) => (l || []).map((o) => o.value).join(' | ');
        return [
            `FAMILIA: ${FAMILIAS[this.familia] || FAMILIAS.personas}`,
            `TIPOS DE SINIESTRO VÁLIDOS: ${lista(this.tiposSiniestro)}`,
            `CAUSAS VÁLIDAS: ${lista(this.causas)}`,
            `TIPOS DE DOCUMENTO VÁLIDOS: ${this.tipos.map((t) => t.label).join(' | ')}`,
            ''
        ].join('\n');
    }

    // Tipo de cada archivo según la IA (sin cambiar el que eligió el ejecutivo).
    aplicarTipos(documentos) {
        if (!Array.isArray(documentos) || !this.tipos.length) { return; }
        const porNombre = new Map();
        // El nombre a veces regresa con su encabezado («=== ARCHIVO: nombre ===»).
        const limpio = (n) => fold(String(n || '').replace(/^[\s=]*ARCHIVO:\s*/i, '').replace(/[\s=]+$/, ''));
        documentos.forEach((d) => {
            const t = d && this.tipos.find((x) => fold(x.label) === fold(d.tipo));
            if (t) { porNombre.set(limpio(d.archivo), t.value); }
        });
        this.archivos = this.archivos.map((a) => (a.tipoDocumentoId || !porNombre.has(fold(a.nombre)) ? a
            : { ...a, tipoDocumentoId: porNombre.get(fold(a.nombre)) }));
    }

    // Factura: XML CFDI, o archivo con folio fiscal que no se clasificó como otro tipo de documento.
    esFactura(a) {
        return !!a.uuid && (!!a.cfdi || !a.tipoDocumentoId || a.tipoDocumentoId === this.tipoFacturas);
    }

    // Revisa las facturas por su folio fiscal: las que ya están en un siniestro y las que vienen dos veces en esta carga
    // (el PDF y el XML de la misma factura no cuentan como repetidas). Lee sin la IA lo que falte. Regresa los avisos.
    @api
    async revisarFacturas() {
        const leidos = [];
        for (const a of this.archivos) {
            // eslint-disable-next-line no-await-in-loop
            leidos.push(a.texto === null ? { ...a, ...(await this.leerArchivo(a)) } : a);
        }
        const facturas = leidos.filter((a) => this.esFactura(a));
        let previas = {};
        const uuids = [...new Set(facturas.map((a) => a.uuid))];
        if (uuids.length) { previas = await facturasRegistradas({ uuids }) || {}; }
        const vistas = new Set();
        const avisos = [];
        this.archivos = leidos.map((a) => {
            if (!this.esFactura(a)) { return a; }
            const llave = `${a.uuid}|${extension(a.nombre)}`;
            let motivo = null;
            if (previas[a.uuid]) { motivo = `ya registrada en ${previas[a.uuid].join(', ')}`; }
            else if (vistas.has(llave)) { motivo = 'viene dos veces en esta carga'; }
            vistas.add(llave);
            if (!motivo) { return a; }
            avisos.push(`${a.nombre}: ${motivo} (folio fiscal ${a.uuid})`);
            return { ...a, estado: `Factura repetida: ${motivo}`, claseEstado: 'estado error' };
        });
        this.repetidas = avisos;
        return avisos;
    }

    // ===== Para registrar =====
    // Archivos para adjuntar al siniestro, con su tipo de documento.
    @api
    archivosParaAdjuntar() {
        return this.archivos.map((a) => ({ file: a.file, nombre: a.nombre, tamano: a.tamano, tipoDocumentoId: a.tipoDocumentoId || null,
            uuid: this.esFactura(a) ? a.uuid : null }));
    }
    // Tipos de documento entregados (para la documentación ingresada de la solicitud).
    @api
    tiposEntregados() {
        return [...new Set(this.archivos.map((a) => a.tipoDocumentoId).filter((t) => t))];
    }
}
