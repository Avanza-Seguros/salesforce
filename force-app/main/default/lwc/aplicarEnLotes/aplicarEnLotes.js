/**
 * @creation date: 02/12/2026
 * @author: Sergio Uribe Toledo - Volestra
 * @description: Aplica una lista grande de movimientos (asegurados, vehículos o ubicaciones) en varias llamadas a Apex.
 *               Cada alta inserta y actualiza varios registros (asegurado, contacto, cobertura, movimiento, solicitud y
 *               detalle del endoso), así que miles de movimientos en una sola transacción rebasan el límite de 10,000
 *               filas de DML. Con pocos movimientos (hasta un lote) se hace una sola llamada, igual que antes.
 *               - El dependiente cuyo titular quedó en un lote anterior se manda con el Id del titular ya creado.
 *               - Los lotes siguientes se agregan a la misma solicitud que abrió el primero.
 *               - La prima capturada del endoso solo se manda si todos los movimientos son de un mismo número de endoso
 *                 (con varios números Apex no la usa; un lote con un solo número sí la tomaría).
 */

// Movimientos por llamada: deja holgura para los registros que crea cada alta y para el tiempo de CPU.
export const LOTE_MOVIMIENTOS = 300;

const vacio = (v) => v === undefined || v === null || String(v).trim() === '';

/**
 * @param {Array} movs: movimientos en el orden en que se aplicarían en una sola llamada (los dependientes con
 *                      titularRef = posición del alta de su titular en esta lista).
 * @param {Function} enviarLote: (lote, opciones) => Promise del resultado de Apex. opciones = { solicitud, solicitudNueva,
 *                      primaEndoso (false si no se debe mandar la prima capturada), numero, total }.
 * @param {Object} config: { solicitud: lo que eligió el usuario ('nueva' o un folio), tamano, alAvanzar(numero, total) }.
 * @return resultado combinado: altas, bajas, cambios, endosos, transaccionId, transacciones, solicitud, ids.
 */
export async function aplicarEnLotes(movs, enviarLote, config = {}) {
    const tamano = config.tamano || LOTE_MOVIMIENTOS;
    const total = Math.max(1, Math.ceil(movs.length / tamano));
    const numeros = new Set(movs.map((m) => (vacio(m.endoso) ? '' : String(m.endoso).trim())).filter((x) => x));
    const primaEndoso = total === 1 || numeros.size <= 1;
    const res = { altas: 0, bajas: 0, cambios: 0, correosOmitidos: 0, endosos: 0, transaccionId: null, transacciones: {}, solicitud: null, ids: [] };
    let solicitud = config.solicitud || 'nueva';
    let solicitudNueva = false;
    for (let n = 0; n < total; n++) {
        const inicio = n * tamano;
        const lote = movs.slice(inicio, inicio + tamano).map((m) => {
            if (m.titularRef === undefined || m.titularRef === null) { return m; }
            // Titular en este mismo lote: su posición dentro del lote; en un lote anterior: su Id ya creado.
            if (m.titularRef >= inicio) { return { ...m, titularRef: m.titularRef - inicio }; }
            const titularId = res.ids[m.titularRef];
            if (!titularId) { throw new Error(`No se encontró el titular ya registrado de ${(m.datos && (m.datos.nombreCompleto || m.datos.nombre)) || 'un dependiente'}.`); }
            return { ...m, titularRef: null, titularId };
        });
        if (config.alAvanzar) { config.alAvanzar(n + 1, total); }
        let r;
        try {
            r = await enviarLote(lote, { solicitud, solicitudNueva, primaEndoso, numero: n + 1, total });
        } catch (e) {
            // El error de Apex llega como objeto de solo lectura: se arma uno nuevo con su mensaje y con cuántos
            // movimientos sí quedaron aplicados en los lotes anteriores.
            throw {
                body: e && e.body,
                message: (e && e.message) || '',
                aplicados: inicio,
                totalMovimientos: movs.length,
                parcial: res
            };
        }
        r = r || {};
        res.altas += r.altas || 0;
        res.bajas += r.bajas || 0;
        res.cambios += r.cambios || 0;
        res.correosOmitidos += r.correosOmitidos || 0;
        res.endosos = Math.max(res.endosos, r.endosos || 0);
        if (!res.transaccionId && r.transaccionId) { res.transaccionId = r.transaccionId; }
        Object.assign(res.transacciones, r.transacciones || {});
        const ids = r.ids || [];
        for (let i = 0; i < lote.length; i++) { res.ids.push(ids[i] || null); }
        // Los demás lotes van a la misma solicitud; si el primero la abrió, siguen como solicitud nueva.
        if (n === 0 && r.solicitud) {
            res.solicitud = r.solicitud;
            solicitudNueva = solicitud === 'nueva' || r.solicitud !== solicitud;
            solicitud = r.solicitud;
        }
        // Copia de lo que regresa Apex (caso del sitio, avisos...): se queda lo del primer lote.
        for (const k of Object.keys(r)) {
            if (!(k in res)) { res[k] = r[k]; }
        }
    }
    return res;
}

/**
 * @return mensaje del error de un envío en lotes, con cuántos movimientos sí quedaron aplicados.
 */
export function avisoParcial(e, mensaje) {
    if (!e || !e.aplicados) { return mensaje; }
    return `Se aplicaron ${e.aplicados} de ${e.totalMovimientos} movimientos; los demás no: ${mensaje}`
        + ' Vuelve a cargar el archivo para aplicar los que faltan (los ya registrados aparecerán como existentes).';
}
