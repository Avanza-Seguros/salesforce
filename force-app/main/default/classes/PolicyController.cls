/**
 *   @name: PolicyController
 *   @version: 1.0
 *   @creation date: 08/07/2026
 *   @author: Sergio Uribe Toledo - Volestra
 *   @description: Apoya al LWC policyCreator: localiza la InsurancePolicy generada por
 *                 el flow del org al pasar la oportunidad a Póliza. La póliza se ubica
 *                 por la cotización origen (SourceQuoteId) y, como respaldo, por las
 *                 cotizaciones de la oportunidad.
 */
public inherited sharing class PolicyController {

	/**
	 * @creation date: 08/07/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Devuelve el Id de la InsurancePolicy asociada a la cotización o a la
	 *               oportunidad indicadas. Primero busca por SourceQuoteId = quoteId; si no
	 *               la encuentra, busca por las cotizaciones de la oportunidad.
	 * @param quoteId: Id de la cotización aceptada (origen de la póliza). Puede ser null.
	 * @param opportunityId: Id de la oportunidad. Puede ser null.
	 * @return Id de la InsurancePolicy encontrada, o null si no existe.
	 */
	@AuraEnabled(cacheable=false)
	public static Id getPolicyIdByQuote(Id quoteId, Id opportunityId) {
		try {
			// 1) Por la cotización origen (SourceQuoteId).
			if (quoteId != null) {
				List<InsurancePolicy> ps = [
					SELECT Id FROM InsurancePolicy
					WHERE SourceQuoteId = :quoteId
					ORDER BY CreatedDate DESC
					LIMIT 1
				];
				if (!ps.isEmpty()) { return ps[0].Id; }
			}
			// 2) Respaldo: por cualquier cotización de la oportunidad.
			if (opportunityId != null) {
				Set<Id> quoteIds = new Set<Id>();
				for (Quote q : [SELECT Id FROM Quote WHERE OpportunityId = :opportunityId]) {
					quoteIds.add(q.Id);
				}
				if (!quoteIds.isEmpty()) {
					List<InsurancePolicy> ps = [
						SELECT Id FROM InsurancePolicy
						WHERE SourceQuoteId IN :quoteIds
						ORDER BY CreatedDate DESC
						LIMIT 1
					];
					if (!ps.isEmpty()) { return ps[0].Id; }
				}
				// 3) Por la oportunidad origen (pólizas creadas desde Crear Póliza).
				for (InsurancePolicy p : [
					SELECT Id FROM InsurancePolicy WHERE SourceOpportunityId = :opportunityId
					ORDER BY CreatedDate DESC LIMIT 1
				]) { return p.Id; }
			}
			return null;
		} catch (Exception e) {
			throw new AuraHandledException('Error al localizar la póliza: ' + e.getMessage());
		}
	}

	/**
	 * @creation date: 02/10/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Devuelve los datos base para crear la póliza desde Crear Póliza (la póliza se crea al subir el
	 * PDF, ya con su número real). Toma de la oportunidad el asegurado y el propietario, y de la cotización
	 * aceptada la aseguradora, el producto, el ramo, la prima, la frecuencia y las fechas, con las mismas reglas
	 * que usaba el flujo Create_Insured_Policy. Los picklists solo se llenan con valores válidos. La vigencia
	 * sale de la cotización cuando la trae (renovaciones y colectivos); si no, inicia hoy y dura un año.
	 * @param opportunityId: Id de la oportunidad (opcional; sin ella solo se devuelven el estatus y las fechas)
	 * @param quoteId: Id de la cotización aceptada (opcional; si no llega se toma la aceptada más reciente)
	 * @return Valores por API name de InsurancePolicy (fechas como AAAA-MM-DD)
	 */
	@AuraEnabled(cacheable=false)
	public static Map<String, Object> datosBasePoliza(Id opportunityId, Id quoteId) {
		Date hoy = Date.today();
		Map<String, Object> base = new Map<String, Object>{
			'Status' => 'Inicial',
			'EffectiveDate' => String.valueOf(hoy),
			'ExpirationDate' => String.valueOf(hoy.addDays(365))
		};
		if (opportunityId == null) { return base; }
		Opportunity opp = [SELECT Id, AccountId, OwnerId FROM Opportunity WHERE Id = :opportunityId LIMIT 1];
		base.put('SourceOpportunityId', opp.Id);
		base.put('NameInsuredId', opp.AccountId);
		base.put('OwnerId', opp.OwnerId);
		List<Quote> qs = quoteId != null
			? [SELECT Id, Aseguradora__c, Product__c, Ramos__c, Prima_Total__c, PrimaAnual__c, TotalPrice, Frecuencia_de_prima__c,
				Vigencia_Inicio__c, ExpirationDate
			   FROM Quote WHERE Id = :quoteId AND OpportunityId = :opportunityId LIMIT 1]
			: [SELECT Id, Aseguradora__c, Product__c, Ramos__c, Prima_Total__c, PrimaAnual__c, TotalPrice, Frecuencia_de_prima__c,
				Vigencia_Inicio__c, ExpirationDate
			   FROM Quote WHERE OpportunityId = :opportunityId AND Status = 'Accepted' ORDER BY CreatedDate DESC LIMIT 1];
		if (qs.isEmpty()) { return base; }
		Quote q = qs[0];
		if (q.Vigencia_Inicio__c != null) {
			hoy = q.Vigencia_Inicio__c;
			base.put('EffectiveDate', String.valueOf(hoy));
			base.put('ExpirationDate', String.valueOf(q.ExpirationDate != null && q.ExpirationDate > hoy ? q.ExpirationDate : hoy.addDays(365)));
		}
		base.put('SourceQuoteId', q.Id);
		base.put('Aseguradora__c', q.Aseguradora__c);
		base.put('ProductId', q.Product__c);
		putPicklist(base, 'PolicyType', InsurancePolicy.PolicyType.getDescribe(), q.Ramos__c);
		putPicklist(base, 'Ramo__c', InsurancePolicy.Ramo__c.getDescribe(), q.Ramos__c);
		Decimal prima = (q.Prima_Total__c != null && q.Prima_Total__c > 0) ? q.Prima_Total__c
			: ((q.PrimaAnual__c != null && q.PrimaAnual__c > 0) ? q.PrimaAnual__c : q.TotalPrice);
		base.put('PremiumAmount', prima);
		base.put('GrossWrittenPremium', prima);
		String frecuencia = String.isBlank(q.Frecuencia_de_prima__c) ? 'Anual' : q.Frecuencia_de_prima__c;
		putPicklist(base, 'PremiumFrequency', InsurancePolicy.PremiumFrequency.getDescribe(), frecuencia);
		Map<String, Integer> diasPago = new Map<String, Integer>{
			'Mensual' => 30, 'Bimestral' => 60, 'Trimestral' => 90, 'Semestral' => 180, 'Anual' => 365
		};
		Integer dias = diasPago.containsKey(q.Frecuencia_de_prima__c) ? diasPago.get(q.Frecuencia_de_prima__c) : 0;
		base.put('PaymentDueDate', String.valueOf(hoy.addDays(dias)));
		return base;
	}

	/**
	 * @creation date: 15/11/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Datos base de una póliza que se emite desde Crear Póliza SIN oportunidad ni cotización (p. ej.
	 * una emisión automática): con lo leído del PDF busca al cliente por RFC o por nombre (si no existe lo crea:
	 * persona o empresa según el RFC / tipo de persona / razón social), la aseguradora del catálogo por su nombre
	 * (o, si la IA no la trae, por el texto de la carátula) y el ramo. Solo se devuelven valores válidos.
	 * @param datosJson: JSON leído del PDF (contratante, rfc, aseguradoNombre, tipoPersona, aseguradora, ramo)
	 * @param textoInicio: Primeros renglones del texto del PDF, para reconocer la aseguradora si la IA no la trae
	 * @return Mapa { apiName: valor } (NameInsuredId, Aseguradora__c, Ramo__c, PolicyType) más _clienteNuevo y
	 * _clienteNombre para el aviso de la pantalla
	 */
	@AuraEnabled
	public static Map<String, Object> datosSinOportunidad(String datosJson, String textoInicio) {
		Map<String, Object> r = new Map<String, Object>();
		Map<String, Object> d = String.isBlank(datosJson)
			? new Map<String, Object>() : (Map<String, Object>) JSON.deserializeUntyped(datosJson);
		Map<String, Object> c = d.get('contratante') instanceof Map<String, Object>
			? (Map<String, Object>) d.get('contratante') : new Map<String, Object>();
		Map<String, Object> a = d.get('asegurado') instanceof Map<String, Object>
			? (Map<String, Object>) d.get('asegurado') : new Map<String, Object>();
		String nombre = primeroNoVacio(new List<Object>{ c.get('nombre'), d.get('aseguradoNombre'), a.get('nombre') });
		String rfc = primeroNoVacio(new List<Object>{ c.get('rfc'), d.get('rfc'), a.get('rfc') });
		rfc = rfc == null ? null : rfc.replaceAll('[^A-Za-z0-9&Ññ]', '').toUpperCase();
		try {
			Account cuenta = cuentaPorRfcONombre(rfc, nombre);
			if (cuenta == null && String.isNotBlank(nombre)) {
				cuenta = cuentaNueva(nombre.normalizeSpace(), rfc, strOf(d.get('tipoPersona')));
				r.put('_clienteNuevo', true);
			}
			if (cuenta != null) {
				r.put('NameInsuredId', cuenta.Id);
				r.put('_clienteNombre', String.isNotBlank(cuenta.Name) ? cuenta.Name : nombre);
			}
		} catch (Exception e) {
			throw new AuraHandledException('No se pudo ubicar o crear al cliente de la póliza: ' + msgLimpio(e));
		}
		Id aseg = aseguradoraPorNombre(strOf(d.get('aseguradora')), textoInicio);
		if (aseg != null) { r.put('Aseguradora__c', aseg); }
		String ramo = ramoDeTexto(primeroNoVacio(new List<Object>{ d.get('ramo'), d.get('tipoPoliza') }));
		putPicklist(r, 'Ramo__c', InsurancePolicy.Ramo__c.getDescribe(), ramo);
		putPicklist(r, 'PolicyType', InsurancePolicy.PolicyType.getDescribe(), ramo);
		// Producto: el igual al plan de la carátula o, si no hay, el de mayor semejanza (aseguradora, ramo y texto).
		try {
			Id producto = ProductoPorSemejanza.buscar(aseg, r.containsKey('Ramo__c') ? (String) r.get('Ramo__c') : ramo, d, textoInicio);
			if (producto != null) {
				r.put('ProductId', producto);
				r.put('_productoNombre', [SELECT Name FROM Product2 WHERE Id = :producto LIMIT 1].Name);
			}
		} catch (Exception e) {
			System.debug(LoggingLevel.WARN, 'datosSinOportunidad: no se pudo elegir el producto: ' + e.getMessage());
		}
		return r;
	}

	/**
	 * @creation date: 15/11/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Busca agentes (Producer) por nombre para elegirlos a mano en Crear Póliza (el buscador estándar
	 * no admite el objeto Producer). Sin texto devuelve los primeros por nombre.
	 * @param texto: Parte del nombre del agente
	 * @return Hasta 20 agentes { id, nombre, tipo }
	 */
	@AuraEnabled(cacheable=true)
	public static List<Map<String, Object>> buscarAgentes(String texto) {
		String t = String.isBlank(texto) ? '%' : '%' + texto.normalizeSpace() + '%';
		List<Map<String, Object>> r = new List<Map<String, Object>>();
		for (Producer x : [SELECT Id, Name, Type FROM Producer WHERE Name LIKE :t ORDER BY Name LIMIT 20]) {
			r.add(new Map<String, Object>{ 'id' => x.Id, 'nombre' => x.Name, 'tipo' => x.Type });
		}
		return r;
	}

	/**
	 * @creation date: 15/11/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Asigna a la póliza el agente elegido a mano en Crear Póliza (póliza sin oportunidad).
	 * @param policyId: Id de la InsurancePolicy
	 * @param producerId: Id del agente (Producer)
	 * @return true si se asignó
	 */
	@AuraEnabled
	public static Boolean asignarAgente(Id policyId, Id producerId) {
		if (policyId == null || producerId == null) { return false; }
		try {
			update new InsurancePolicy(Id = policyId, ProducerId = producerId);
			return true;
		} catch (Exception e) {
			throw new AuraHandledException('No se pudo asignar el agente a la póliza: ' + msgLimpio(e));
		}
	}

	private static String primeroNoVacio(List<Object> valores) {
		for (Object v : valores) {
			String t = strOf(v);
			if (String.isNotBlank(t) && t.toLowerCase() != 'null') { return t.trim(); }
		}
		return null;
	}

	// Cliente existente: por RFC (de persona o de empresa) y, si no, por nombre: primero exacto y luego normalizado
	// (sin acentos, puntuación ni "S.A. de C.V.", y sin importar el orden de las palabras), porque la carátula
	// escribe el nombre distinto que la cuenta ("DI VECE CASIR, MARIO ALESSANDRO" / "Mario Alessandro Di Vece Casir").
	@TestVisible
	private static Account cuentaPorRfcONombre(String rfc, String nombre) {
		Map<String, Schema.SObjectField> campos = Schema.SObjectType.Account.fields.getMap();
		if (String.isNotBlank(rfc) && rfc.length() >= 10) {
			List<String> filtros = new List<String>();
			if (campos.containsKey('rfc__pc')) { filtros.add('RFC__pc = :rfc'); }
			if (campos.containsKey('rfc__c')) { filtros.add('RFC__c = :rfc'); }
			if (!filtros.isEmpty()) {
				List<Account> xs = Database.query('SELECT Id, Name FROM Account WHERE ' + String.join(filtros, ' OR ')
					+ ' ORDER BY CreatedDate LIMIT 1');
				if (!xs.isEmpty()) { return xs[0]; }
			}
		}
		if (String.isBlank(nombre)) { return null; }
		String n = nombre.normalizeSpace().left(255);
		for (Account x : [SELECT Id, Name FROM Account WHERE Name = :n ORDER BY CreatedDate LIMIT 1]) { return x; }
		return cuentaPorNombreNormalizado(n);
	}

	// Formas jurídicas y conectores que no distinguen a un cliente ("S.A. de C.V.", "S. de R.L.", "A.C.", "y").
	private static final String SUFIJOS_NOMBRE = '\\b(S ?A ?P ?I|S ?A ?B|S ?A|S ?C|A ?C|S ?DE ?R ?L|S ?R ?L|DE ?C ?V|C ?V|'
		+ 'DE|R ?L|SOCIEDAD ANONIMA|CAPITAL VARIABLE|SOCIEDAD CIVIL|ASOCIACION CIVIL|SOCIEDAD|Y|AND)\\b';

	/**
	 * @creation date: 17/11/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Llave de comparación del nombre de un cliente: mayúsculas, sin acentos ni puntuación, sin la
	 * forma jurídica y con las palabras en orden alfabético ("DI VECE CASIR, MARIO" y "Mario Di Vece Casir" dan
	 * la misma llave).
	 * @param nombre: Nombre del cliente
	 * @return Llave; null si no queda ninguna palabra
	 */
	@TestVisible
	private static String claveNombreCliente(String nombre) {
		if (String.isBlank(nombre)) { return null; }
		String s = nombre.toUpperCase();
		s = s.replaceAll('[ÁÀÄÂ]', 'A').replaceAll('[ÉÈËÊ]', 'E').replaceAll('[ÍÌÏÎ]', 'I')
			.replaceAll('[ÓÒÖÔ]', 'O').replaceAll('[ÚÙÜÛ]', 'U').replace('Ñ', 'N');
		s = s.replace('&', ' Y ').replaceAll('[^A-Z0-9 ]', ' ').normalizeSpace();
		String sinSufijos = s.replaceAll(SUFIJOS_NOMBRE, ' ').normalizeSpace();
		if (String.isNotBlank(sinSufijos)) { s = sinSufijos; }
		if (String.isBlank(s)) { return null; }
		List<String> palabras = s.split(' ');
		palabras.sort();
		return String.join(palabras, ' ');
	}

	/**
	 * @creation date: 17/11/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Busca el cliente cuyo nombre normalizado es igual al del PDF. Trae como candidatos las cuentas
	 * que contienen sus dos palabras más largas (con comodín en vocales y N, que pueden llevar acento o Ñ en la
	 * cuenta) y se queda con la más antigua cuya llave coincide.
	 * @param nombre: Nombre del cliente leído del PDF
	 * @return Cuenta existente; null si no hay
	 */
	@TestVisible
	private static Account cuentaPorNombreNormalizado(String nombre) {
		String clave = claveNombreCliente(nombre);
		if (clave == null) { return null; }
		List<String> palabras = clave.split(' ');
		List<String> largas = new List<String>();
		for (String p : palabras) { if (p.length() >= 3) { largas.add(p); } }
		if (largas.isEmpty()) { return null; }
		// Las dos palabras más largas filtran los candidatos.
		for (Integer i = 0; i < largas.size(); i++) {
			for (Integer j = i + 1; j < largas.size(); j++) {
				if (largas[j].length() > largas[i].length()) { String t = largas[i]; largas[i] = largas[j]; largas[j] = t; }
			}
		}
		String p1 = '%' + largas[0].replaceAll('[AEIOUN]', '_') + '%';
		String p2 = '%' + (largas.size() > 1 ? largas[1] : largas[0]).replaceAll('[AEIOUN]', '_') + '%';
		for (Account x : [
			SELECT Id, Name FROM Account WHERE Name LIKE :p1 AND Name LIKE :p2 ORDER BY CreatedDate LIMIT 500
		]) {
			if (claveNombreCliente(x.Name) == clave) { return x; }
		}
		return null;
	}

	// Cliente nuevo: empresa si es persona moral (RFC de 12, tipo "Moral" o razón social); si no, cuenta personal.
	@TestVisible
	private static Account cuentaNueva(String nombre, String rfc, String tipoPersona) {
		String n = ' ' + nombre.toUpperCase().replace('.', '').replace(',', ' ').normalizeSpace() + ' ';
		Boolean moral = (tipoPersona != null && tipoPersona.toLowerCase().startsWith('moral'))
			|| (rfc != null && rfc.length() == 12)
			|| Pattern.matches('.*\\s(SA|SAB|SAPI|S DE RL|SC|AC|SOFOM|SPR|SRL)(\\s.*)?', n)
			|| n.contains('SOCIEDAD') || n.contains('ASOCIACION');
		Map<String, Schema.SObjectField> campos = Schema.SObjectType.Account.fields.getMap();
		Map<String, Schema.RecordTypeInfo> rts = Schema.SObjectType.Account.getRecordTypeInfosByDeveloperName();
		Account acc = new Account();
		Id personal = null;
		for (RecordType rt : [SELECT Id FROM RecordType WHERE SObjectType = 'Account' AND IsPersonType = true AND IsActive = true LIMIT 1]) {
			personal = rt.Id;
		}
		if (!moral && personal != null) {
			// "MARIA ISABEL LAZO CORVERA": los dos últimos son los apellidos.
			List<String> partes = nombre.split(' ');
			Integer corte = partes.size() >= 3 ? partes.size() - 2 : (partes.size() == 2 ? 1 : 0);
			List<String> nombres = new List<String>();
			List<String> apellidos = new List<String>();
			for (Integer i = 0; i < partes.size(); i++) {
				if (i < corte) { nombres.add(partes[i]); } else { apellidos.add(partes[i]); }
			}
			acc.RecordTypeId = personal;
			if (!nombres.isEmpty()) { acc.put('FirstName', String.join(nombres, ' ').left(40)); }
			acc.put('LastName', String.join(apellidos, ' ').left(80));
			if (String.isNotBlank(rfc) && campos.containsKey('rfc__pc')) { acc.put('RFC__pc', rfc); }
		} else {
			acc.Name = nombre.left(255);
			Schema.RecordTypeInfo rt = rts.get('Business_Account');
			if (rt != null && rt.isAvailable()) { acc.RecordTypeId = rt.getRecordTypeId(); }
			// Annual Revenue es obligatorio para cuentas empresariales (regla de validación).
			acc.AnnualRevenue = 0;
			if (String.isNotBlank(rfc) && campos.containsKey('rfc__c')) { acc.put('RFC__c', rfc); }
		}
		insert acc;
		return [SELECT Id, Name FROM Account WHERE Id = :acc.Id];
	}

	// Aseguradora del catálogo cuyo nombre (sin "Seguros", "México", "S.A. de C.V."...) coincide con el de la IA; si la
	// IA no trae una, la que aparezca primero en el texto de la carátula.
	@TestVisible
	private static Id aseguradoraPorNombre(String nombre, String texto) {
		String buscado = claveAseguradora(nombre);
		String t = ' ' + claveAseguradora(texto) + ' ';
		String tCompleto = ' ' + (texto == null ? '' : normKey(texto).replaceAll('[^a-z0-9+ ]', ' ').normalizeSpace()) + ' ';
		Id porTexto = null;
		Integer mejor = null;
		// Nombres cortos que también son palabras comunes: en el texto solo cuentan con el nombre completo.
		Set<String> comunes = new Set<String>{ 'plan', 'latino', 'atlas', 'continental', 'insignia', 'continental assist' };
		for (Aseguradora__c x : [SELECT Id, Name FROM Aseguradora__c ORDER BY Name LIMIT 500]) {
			String k = claveAseguradora(x.Name);
			if (k.length() < 3) { continue; }
			if (String.isNotBlank(buscado) && (buscado == k || (' ' + buscado + ' ').contains(' ' + k + ' ')
				|| (buscado.length() >= 3 && (' ' + k + ' ').contains(' ' + buscado + ' '))
				|| (k.split(' ')[0].length() >= 4 && k.split(' ')[0] == buscado.split(' ')[0]))) {
				return x.Id;
			}
			String completo = normKey(x.Name).replaceAll('[^a-z0-9+ ]', ' ').normalizeSpace();
			Integer i = tCompleto.indexOf(' ' + completo + ' ');
			if (i < 0 && !comunes.contains(k)) { i = t.indexOf(' ' + k + ' '); }
			if (i >= 0 && (mejor == null || i < mejor)) { mejor = i; porTexto = x.Id; }
		}
		return String.isBlank(buscado) ? porTexto : null;
	}

	@TestVisible
	private static String claveAseguradora(String s) {
		if (String.isBlank(s)) { return ''; }
		String r = ' ' + normKey(s).replaceAll('[^a-z0-9+ ]', ' ').normalizeSpace() + ' ';
		for (String w : new List<String>{ 'seguros', 'seguro', 'mexico', 'sa', 'de', 'cv', 's', 'a', 'c', 'v', 'compania', 'cia' }) {
			r = r.replace(' ' + w + ' ', ' ');
			r = r.replace(' ' + w + ' ', ' ');
		}
		return r.normalizeSpace();
	}

	// Ramo del catálogo a partir del texto de la IA ("Gastos Médicos Mayores" -> GMM, "Daños" -> Danos...).
	@TestVisible
	private static String ramoDeTexto(String ramo) {
		if (String.isBlank(ramo)) { return null; }
		String r = ' ' + normKey(ramo).replaceAll('[^a-z ]', ' ').normalizeSpace() + ' ';
		if (r.contains('auto') || r.contains('vehic') || r.contains('flotilla')) { return 'Automoviles'; }
		if (r.contains('gastos medicos') || r.contains(' gmm ') || r.contains('salud') || r.contains('accidentes personales')) { return 'GMM'; }
		if (r.contains('dental')) { return 'Dental'; }
		if (r.contains('vision')) { return 'Vision'; }
		if (r.contains('viaje')) { return 'Viajes'; }
		if (r.contains('mascota')) { return 'Mascotas'; }
		if (r.contains('fianza')) { return 'Fianzas'; }
		if (r.contains('vida')) { return 'Vida'; }
		if (r.contains('empresarial')) { return 'Empresarial'; }
		if (r.contains('responsabilidad') || r.contains(' rc ')) { return 'RC'; }
		if (r.contains('dano') || r.contains('hogar') || r.contains('incendio') || r.contains('transporte')
			|| r.contains('equipo') || r.contains('casa') || r.contains('todo riesgo')) { return 'Danos'; }
		return ramo;
	}

	/**
	 * @creation date: 02/10/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Agrega al mapa el valor de un picklist solo si es un valor activo del campo (sin importar
	 * mayúsculas ni acentos), para no romper el guardado con un valor fuera del catálogo.
	 * @param base: Mapa de valores por API name
	 * @param campo: API name del campo
	 * @param f: Describe del campo picklist
	 * @param valor: Valor propuesto
	 * @return void
	 */
	private static void putPicklist(Map<String, Object> base, String campo, Schema.DescribeFieldResult f, String valor) {
		if (String.isBlank(valor)) { return; }
		String buscado = normKey(valor);
		for (Schema.PicklistEntry pe : f.getPicklistValues()) {
			if (pe.isActive() && normKey(pe.getValue()) == buscado) { base.put(campo, pe.getValue()); return; }
		}
	}

	// Banderas que manda Crear Póliza en el JSON de datos al emitir un colectivo con varios archivos.
	@TestVisible private static final String SIN_CARATULA = '_sinCaratula';
	@TestVisible private static final String VEHICULOS_ARCHIVO = '_vehiculosArchivo';
	@TestVisible private static final String UBICACIONES_ARCHIVO = '_ubicacionesArchivo';
	// Campos de la póliza que nunca se tocan al complementarla (los fija la emisión o son automáticos).
	private static final Set<String> NO_COMPLEMENTAR = new Set<String>{
		'status', 'nameinsuredid', 'productid', 'sourcequoteid', 'sourceopportunityid', 'ownerid', 'aseguradora__c',
		'policytype', 'ramo__c', 'policyterm', 'saledate', 'cancellationeffectivedate', 'cancellationdate',
		'currentdueamount', 'pastdueamount', 'paidtodate', 'totalsuminsured', 'isrenewedpolicy'
	};

	// API Name del Prompt Template y de su variable de entrada (Prompt Builder).
	private static final String PROMPT_TEMPLATE_API_NAME = 'Analizador_Poliza_Auto';
	private static final String PROMPT_INPUT_PARAM = 'Input:TextoPoliza';

	/**
	 * @creation date: 10/07/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Envía a Einstein (Prompt Template) el texto extraído de un PDF de póliza
	 *               y devuelve el JSON con los datos de la póliza para llenar el formulario.
	 *               El texto se extrae en el navegador (pdf.js); aquí solo se llama al prompt.
	 * @param textoPoliza: texto plano de la póliza (extraído del PDF en el LWC).
	 * @return cadena JSON con los datos de la póliza (limpia de fences de código), o '' si falla.
	 */
	@AuraEnabled(cacheable=false)
	public static String analizarPoliza(String textoPoliza) {
		if (String.isBlank(textoPoliza)) {
			throw new AuraHandledException('No se recibió texto de la póliza para analizar.');
		}
		if (Test.isRunningTest()) { return '{}'; }
		try {
			String texto = textoPoliza.length() > 100000
				? textoPoliza.substring(0, 100000)
				: textoPoliza;

			ConnectApi.WrappedValue wrapped = new ConnectApi.WrappedValue();
			wrapped.value = texto;
			Map<String, ConnectApi.WrappedValue> inputParams = new Map<String, ConnectApi.WrappedValue>();
			inputParams.put(PROMPT_INPUT_PARAM, wrapped);

			ConnectApi.EinsteinPromptTemplateGenerationsInput genInput = new ConnectApi.EinsteinPromptTemplateGenerationsInput();
			genInput.additionalConfig = new ConnectApi.EinsteinLlmAdditionalConfigInput();
			genInput.additionalConfig.applicationName = 'PromptBuilderPreview';
			genInput.isPreview = false;
			genInput.inputParams = inputParams;

			ConnectApi.EinsteinPromptTemplateGenerationsRepresentation gen =
				ConnectApi.EinsteinLLM.generateMessagesForPromptTemplate(PROMPT_TEMPLATE_API_NAME, genInput);

			if (gen != null && gen.generations != null && !gen.generations.isEmpty() && String.isNotBlank(gen.generations[0].text)) {
				return completarNumeroPoliza(cleanJson(gen.generations[0].text), texto);
			}
			throw new AuraHandledException('La IA no devolvió información de la póliza.');
		} catch (AuraHandledException ahe) {
			// Se re-lanza tal cual para conservar el mensaje real (si no, queda "Script-thrown exception").
			throw ahe;
		} catch (Exception e) {
			throw new AuraHandledException('Error al analizar la póliza: ' + e.getMessage());
		}
	}

	/**
	 * @creation date: 27/10/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Si la IA no devolvió el número de póliza, lo toma del texto del PDF por su etiqueta
	 * ("Póliza", "Código de Voucher", "Certificado", "Folio"…). Sin número no se puede crear la póliza.
	 * @param jsonIa: JSON devuelto por la IA
	 * @param texto: Texto del PDF
	 * @return JSON con el número de póliza completado (o igual si no se encontró)
	 */
	@TestVisible
	private static String completarNumeroPoliza(String jsonIa, String texto) {
		Map<String, Object> d;
		try {
			d = (Map<String, Object>) JSON.deserializeUntyped(jsonIa);
		} catch (Exception e) {
			return jsonIa;
		}
		if (d == null || String.isNotBlank(strOf(d.get('numeroPoliza')))) { return jsonIa; }
		String numero = numeroPolizaDesdeTexto(texto);
		if (String.isBlank(numero)) { return jsonIa; }
		d.put('numeroPoliza', numero);
		return JSON.serialize(d);
	}

	/**
	 * @creation date: 27/10/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Busca el número de póliza por su etiqueta, en el mismo renglón o en el siguiente
	 * (ej. "Código de Voucher" / "CA-Z7B2GBN-MX"). El valor debe traer al menos un dígito.
	 * @param texto: Texto del PDF
	 * @return Número encontrado; null si no hay
	 */
	@TestVisible
	private static String numeroPolizaDesdeTexto(String texto) {
		if (String.isBlank(texto)) { return null; }
		String etiqueta = '(?i)^.*?(p[oó]liza|c[oó]digo de voucher|voucher|certificado|folio)'
			+ '(\\s+(no\\.?|n[uú]m\\.?|n[uú]mero))?\\s*[:#.]?\\s*';
		String valor = '([A-Z0-9][A-Z0-9\\-/]{3,}[A-Z0-9])';
		List<String> lineas = texto.split('\\r?\\n');
		for (Integer i = 0; i < lineas.size(); i++) {
			String l = lineas[i].trim();
			Matcher m = Pattern.compile(etiqueta + valor + '\\b.*$').matcher(l);
			if (m.matches() && m.group(4).containsAny('0123456789')) { return m.group(4); }
			if (Pattern.matches(etiqueta, l) && i + 1 < lineas.size()) {
				String sig = lineas[i + 1].trim().split('\\s+')[0];
				if (Pattern.matches(valor, sig) && sig.containsAny('0123456789')) { return sig; }
			}
		}
		return null;
	}

	/**
	 * @creation date: 10/07/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Limpia la respuesta de la IA: quita los bloques de Markdown (```json) y recorta del primer "{"
	 * al último "}" para dejar solo el JSON.
	 * @param raw: Texto devuelto por el modelo
	 * @return JSON limpio listo para deserializar
	 */
	private static String cleanJson(String raw) {
		if (String.isBlank(raw)) { return '{}'; }
		String payload = raw.trim();
		if (payload.startsWith('```')) {
			payload = payload.replaceFirst('^```[a-zA-Z]*', '').trim();
			if (payload.endsWith('```')) {
				payload = payload.substring(0, payload.length() - 3).trim();
			}
		}
		Integer start = payload.indexOf('{');
		Integer last = payload.lastIndexOf('}');
		if (start < 0 || last < start) { return '{}'; }
		return JsonIa.repararTextos(payload.substring(start, last + 1));
	}

	/**
	 * @creation date: 27/07/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Al emitir la póliza crea el vínculo póliza–bien (InsurancePolicyAsset). Reúsa el Asset creado
	 * por la oportunidad si existe; si no, crea uno con los datos del vehículo o bien asegurado. Es idempotente.
	 * @param policyId: Id de la InsurancePolicy
	 * @return Id del InsurancePolicyAsset creado o existente; null si no hay bien que ligar
	 */
	@AuraEnabled
	public static Id crearVinculoBien(Id policyId) {
		return crearVinculoBien(policyId, null);
	}

	/**
	 * @creation date: 26/10/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Crea el vínculo póliza–bien ligando el CustomerProperty indicado. Si no se indica, en Autos
	 * usa el vehículo más reciente del asegurado y en los demás ramos el bien creado para esta póliza; si no
	 * existe, lo crea (Insurance Policy Asset siempre necesita un CustomerProperty). Si el vínculo ya existe sin
	 * bien, se le asigna. Es idempotente.
	 * @param policyId: Id de la InsurancePolicy
	 * @param customerPropertyId: Id del CustomerProperty a ligar (opcional)
	 * @return Id del InsurancePolicyAsset creado o existente; null si no hay bien que ligar
	 */
	private static Id crearVinculoBien(Id policyId, Id customerPropertyId) {
		if (policyId == null) {
			throw new AuraHandledException('No se recibió la póliza para vincular el bien.');
		}
		try {
			// 1) Datos de la póliza.
			InsurancePolicy pol = [
				SELECT Id, Name, NameInsuredId, SourceOpportunityId, SourceQuoteId,
					   Ramo__c, ProductId, PremiumAmount, EffectiveDate, ExpirationDate
				FROM InsurancePolicy
				WHERE Id = :policyId
				LIMIT 1
			];

			// 2) Cuenta del asegurado (por la oportunidad origen o por NameInsured).
			Id accountId = resolverCuentaDePoliza(pol);
			Schema.DescribeFieldResult cpField = InsurancePolicyAsset.CustomerPropertyId.getDescribe();
			Boolean aceptaCp = campoAcepta(cpField, CustomerProperty.SObjectType);

			// 3) Bien del cliente (CustomerProperty) a ligar.
			// Para ramos que NO son de autos (GMM, Vida, Daños, Mascotas) no se liga un vehículo de otra
			// póliza: se usa el bien de esta póliza o se crea uno. Si el ramo viene vacío, se permite el vehículo.
			Boolean ramoNoAuto = String.isNotBlank(pol.Ramo__c) && !normKey(pol.Ramo__c).contains('auto');
			CustomerProperty bienCliente = null;
			if (customerPropertyId != null) {
				for (CustomerProperty cp : [SELECT Id, Name, Description FROM CustomerProperty WHERE Id = :customerPropertyId]) {
					bienCliente = cp;
				}
			} else if (accountId != null && aceptaCp) {
				if (!ramoNoAuto) {
					for (CustomerProperty cp : [
						SELECT Id, Name, Description FROM CustomerProperty
						WHERE PrimaryOwnerId = :accountId AND (Vin != null OR Make != null OR ModelName != null)
						ORDER BY LastModifiedDate DESC LIMIT 1
					]) { bienCliente = cp; }
				}
				if (bienCliente == null) {
					Id cpId = guardarBienGenerico(pol, accountId, null);
					bienCliente = [SELECT Id, Name, Description FROM CustomerProperty WHERE Id = :cpId];
				}
			}

			// 4) Si ya existe el vínculo, no duplicar (idempotente); solo se le liga el bien si no lo tiene.
			List<InsurancePolicyAsset> existentes = [
				SELECT Id, CustomerPropertyId, AssetCode FROM InsurancePolicyAsset
				WHERE InsurancePolicyId = :policyId
				ORDER BY CreatedDate ASC LIMIT 1
			];
			if (!existentes.isEmpty()) {
				InsurancePolicyAsset ex = existentes[0];
				// Póliza individual: un solo bien, inciso 1.
				if (String.isBlank(ex.AssetCode) && [SELECT COUNT() FROM InsurancePolicyAsset WHERE InsurancePolicyId = :policyId] == 1) {
					update new InsurancePolicyAsset(Id = ex.Id, AssetCode = '1');
				}
				// Sin bien, o con otro bien cuando se indica el vehículo del PDF (al volver a analizarlo): se liga el indicado.
				Boolean religar = customerPropertyId != null && ex.CustomerPropertyId != customerPropertyId;
				if ((ex.CustomerPropertyId == null || religar) && bienCliente != null && aceptaCp) {
					ex.CustomerPropertyId = bienCliente.Id;
					if (String.isNotBlank(bienCliente.Description)) { ex.AssetName = bienCliente.Description.split('\n')[0].trim().left(255); }
					update ex;
				}
				return ex.Id;
			}

			// 5) Bien a ligar. Si hay CustomerProperty y el campo lo acepta, se usa ese
			//    (no se crea Asset). Si no, se reúsa/crea un Asset como respaldo.
			Boolean usarCustomerProperty = (bienCliente != null && aceptaCp);
			Id assetId = null;
			String assetName = null;
			if (!usarCustomerProperty) {
				if (pol.SourceOpportunityId != null) {
					for (Asset a : [
						SELECT Id, Name FROM Asset
						WHERE Oportunidad__c = :pol.SourceOpportunityId
						ORDER BY CreatedDate DESC LIMIT 1
					]) {
						assetId = a.Id;
						assetName = a.Name;
					}
				}
				if (assetId == null && campoAcepta(cpField, Asset.SObjectType)) {
					String nombreBien = String.isNotBlank(pol.Ramo__c)
						? ('Bien asegurado - ' + pol.Ramo__c)
						: 'Bien asegurado';
					Asset nuevo = new Asset(Name = nombreBien.left(255));
					if (accountId != null) { nuevo.AccountId = accountId; }
					if (pol.ProductId != null) { nuevo.Product2Id = pol.ProductId; }
					nuevo.put('Oportunidad__c', pol.SourceOpportunityId);
					insert nuevo;
					assetId = nuevo.Id;
					assetName = nuevo.Name;
				}
			}

			// 6) Crear el vínculo póliza-bien.
			String nombreVinculo = (bienCliente != null && String.isNotBlank(bienCliente.Description))
				? bienCliente.Description.split('\n')[0].trim()
				: (bienCliente != null && String.isNotBlank(bienCliente.Name))
				? bienCliente.Name
				: (String.isNotBlank(assetName)
					? assetName
					: (String.isNotBlank(pol.Ramo__c) ? ('Bien asegurado - ' + pol.Ramo__c) : 'Bien asegurado'));
			InsurancePolicyAsset ipa = new InsurancePolicyAsset(
				InsurancePolicyId = policyId,
				AssetName = nombreVinculo.left(255),
				AssetCode = '1',
				IsActive = true
			);
			// CustomerPropertyId puede apuntar a CustomerProperty o a Asset según el org.
			// Se prioriza el CustomerProperty del cliente (donde vive el vehículo/bien);
			// si el campo no lo acepta o no hay bien, se usa el Asset como respaldo.
			if (bienCliente != null && aceptaCp) {
				ipa.CustomerPropertyId = bienCliente.Id;
			} else if (assetId != null && campoAcepta(cpField, Asset.SObjectType)) {
				ipa.CustomerPropertyId = assetId;
			}
			if (pol.ProductId != null) { ipa.ProductId = pol.ProductId; }
			if (pol.PremiumAmount != null) { ipa.StandardPremiumAmount = pol.PremiumAmount; }
			if (pol.EffectiveDate != null) { ipa.EffectiveFromDate = pol.EffectiveDate.date(); }
			if (pol.ExpirationDate != null) { ipa.EffectiveToDate = pol.ExpirationDate.date(); }
			insert ipa;
			return ipa.Id;
		} catch (AuraHandledException ahe) {
			throw ahe;
		} catch (DmlException e) {
			throw new AuraHandledException('No se pudo crear el vínculo póliza-bien: ' + detalleDml(e));
		} catch (Exception e) {
			throw new AuraHandledException('No se pudo crear el vínculo póliza-bien: ' + e.getMessage());
		}
	}

	/**
	 * @creation date: 17/09/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Indica si un campo de tipo lookup acepta registros del objeto indicado.
	 * @param f: Describe del campo a revisar
	 * @param objetivo: Objeto que se quiere asignar al lookup
	 * @return true si el lookup apunta a ese objeto
	 */
	private static Boolean campoAcepta(Schema.DescribeFieldResult f, Schema.SObjectType objetivo) {
		if (f == null || objetivo == null) { return false; }
		for (Schema.SObjectType t : f.getReferenceTo()) {
			if (t == objetivo) { return true; }
		}
		return false;
	}

	/**
	 * @creation date: 27/07/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Obtiene la cuenta del asegurado de la póliza: la de la oportunidad origen o, si NameInsured es
	 * una cuenta, esa misma.
	 * @param pol: Póliza con NameInsuredId y SourceOpportunityId consultados
	 * @return Id de la cuenta del asegurado; null si no se puede resolver
	 */
	private static Id resolverCuentaDePoliza(InsurancePolicy pol) {
		if (pol.SourceOpportunityId != null) {
			for (Opportunity o : [SELECT AccountId FROM Opportunity WHERE Id = :pol.SourceOpportunityId LIMIT 1]) {
				if (o.AccountId != null) { return o.AccountId; }
			}
		}
		if (pol.NameInsuredId != null && ((Id) pol.NameInsuredId).getSObjectType() == Account.SObjectType) {
			return (Id) pol.NameInsuredId;
		}
		return null;
	}

	/**
	 * @creation date: 06/08/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Guarda el PDF seleccionado como archivo de la póliza. Es idempotente: si ya existe un archivo
	 * con el mismo nombre ligado a la póliza, no lo duplica.
	 * @param base64: Contenido del PDF en Base64
	 * @param nombreArchivo: Nombre del archivo
	 * @param policyId: Id de la InsurancePolicy
	 * @return Id del ContentDocument ligado a la póliza
	 */
	@AuraEnabled
	public static Id guardarArchivoEnPoliza(String base64, String nombreArchivo, Id policyId) {
		if (String.isBlank(base64) || policyId == null) { return null; }
		try {
			String nombre = String.isBlank(nombreArchivo) ? 'Poliza.pdf' : nombreArchivo;
			// Evita duplicar: busca un archivo con el mismo nombre ya ligado a la póliza.
			Set<Id> docsLigados = new Set<Id>();
			for (ContentDocumentLink cdl : [
				SELECT ContentDocumentId FROM ContentDocumentLink WHERE LinkedEntityId = :policyId
			]) {
				docsLigados.add(cdl.ContentDocumentId);
			}
			if (!docsLigados.isEmpty()) {
				for (ContentVersion cvExist : [
					SELECT ContentDocumentId FROM ContentVersion
					WHERE ContentDocumentId IN :docsLigados AND Title = :nombre LIMIT 1
				]) {
					return cvExist.ContentDocumentId;
				}
			}
			ContentVersion cv = new ContentVersion(
				Title = nombre,
				PathOnClient = nombre,
				VersionData = EncodingUtil.base64Decode(base64),
				Origin = 'H'
			);
			insert cv;
			ContentVersion stored = [
				SELECT ContentDocumentId FROM ContentVersion WHERE Id = :cv.Id LIMIT 1
			];
			insert new ContentDocumentLink(
				ContentDocumentId = stored.ContentDocumentId,
				LinkedEntityId = policyId,
				ShareType = 'V',
				Visibility = 'AllUsers'
			);
			return stored.ContentDocumentId;
		} catch (Exception e) {
			throw new AuraHandledException('No se pudo guardar el archivo en la póliza: ' + e.getMessage());
		}
	}

	/**
	 * @creation date: 13/11/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Al volver a emitir una póliza que ya existe desde una oportunidad, la liga a esa oportunidad y a su
	 * cotización aceptada (y llena producto y aseguradora) solo si la póliza no los tiene. No le quita la póliza a otra
	 * oportunidad.
	 * @param policyId: Id de la InsurancePolicy existente
	 * @param opportunityId: Id de la oportunidad desde la que se emite
	 * @param quoteId: Id de la cotización (opcional; si no llega, la aceptada más reciente)
	 * @return API names de los campos que se llenaron
	 */
	@AuraEnabled
	public static List<String> ligarOportunidadPoliza(Id policyId, Id opportunityId, Id quoteId) {
		List<String> llenados = new List<String>();
		if (policyId == null || opportunityId == null) { return llenados; }
		try {
			Map<String, Object> base = datosBasePoliza(opportunityId, quoteId);
			InsurancePolicy pol = [
				SELECT Id, SourceOpportunityId, SourceQuoteId, ProductId, Aseguradora__c FROM InsurancePolicy WHERE Id = :policyId LIMIT 1
			];
			InsurancePolicy upd = new InsurancePolicy(Id = policyId);
			if (pol.SourceOpportunityId == null) { upd.SourceOpportunityId = opportunityId; llenados.add('SourceOpportunityId'); }
			Map<String, Object> actuales = new Map<String, Object>{
				'SourceQuoteId' => pol.SourceQuoteId, 'ProductId' => pol.ProductId, 'Aseguradora__c' => pol.Aseguradora__c
			};
			for (String campo : actuales.keySet()) {
				if (actuales.get(campo) == null && base.get(campo) != null) {
					upd.put(campo, base.get(campo));
					llenados.add(campo);
				}
			}
			if (!llenados.isEmpty()) { update upd; }
			return llenados;
		} catch (Exception e) {
			throw new AuraHandledException('No se pudo ligar la póliza a la oportunidad: ' + msgLimpio(e));
		}
	}

	/**
	 * @creation date: 10/11/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Complementa una póliza que ya existe con los datos leídos de sus archivos (carátula de un
	 * colectivo cargada después, o con otro archivo): solo llena los campos que están vacíos, nunca sobrescribe lo
	 * ya capturado. Convierte cada valor al tipo del campo (fechas, Fecha/Hora a mediodía GMT, números, picklists
	 * solo con valores activos y textos recortados a su longitud) y omite los campos que no existen, no son
	 * editables o los fija la emisión (estatus, asegurado, producto, aseguradora, ramo...).
	 * @param policyId: Id de la InsurancePolicy
	 * @param camposJson: JSON { apiName: valor } con los valores propuestos
	 * @return Lista con los API names de los campos que se llenaron
	 */
	@AuraEnabled
	public static List<String> complementarCamposPoliza(Id policyId, String camposJson) {
		if (policyId == null) { throw new AuraHandledException('No se recibió la póliza a complementar.'); }
		Map<String, Object> propuestos = String.isBlank(camposJson)
			? new Map<String, Object>() : (Map<String, Object>) JSON.deserializeUntyped(camposJson);
		Map<String, Schema.SObjectField> campos = InsurancePolicy.SObjectType.getDescribe().fields.getMap();
		Map<String, Schema.DescribeFieldResult> aplicables = new Map<String, Schema.DescribeFieldResult>();
		for (String k : propuestos.keySet()) {
			Schema.SObjectField f = campos.get(k.toLowerCase());
			if (f == null || NO_COMPLEMENTAR.contains(k.toLowerCase())) { continue; }
			Schema.DescribeFieldResult dfr = f.getDescribe();
			if (!dfr.isUpdateable()) { continue; }
			aplicables.put(dfr.getName(), dfr);
		}
		List<String> llenados = new List<String>();
		if (aplicables.isEmpty()) { return llenados; }
		SObject pol = Database.query('SELECT Id, ' + String.join(new List<String>(aplicables.keySet()), ', ')
			+ ' FROM InsurancePolicy WHERE Id = :policyId LIMIT 1');
		for (String campo : aplicables.keySet()) {
			Object actual = pol.get(campo);
			if (actual != null && !(actual instanceof String && String.isBlank((String) actual))) { continue; }
			Object valor = valorParaCampo(aplicables.get(campo), findValor(propuestos, campo));
			if (valor == null) { continue; }
			pol.put(campo, valor);
			llenados.add(campo);
		}
		if (llenados.isEmpty()) { return llenados; }
		try {
			update pol;
		} catch (Exception e) {
			throw new AuraHandledException('No se pudo complementar la póliza: ' + msgLimpio(e));
		}
		return llenados;
	}

	// Valor propuesto por API name sin importar mayúsculas.
	private static Object findValor(Map<String, Object> m, String campo) {
		for (String k : m.keySet()) { if (k.equalsIgnoreCase(campo)) { return m.get(k); } }
		return null;
	}

	/**
	 * @creation date: 10/11/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Convierte un valor del JSON al tipo del campo; null si está vacío o no es válido para el campo.
	 * @param f: Describe del campo
	 * @param v: Valor propuesto
	 * @return Valor convertido o null
	 */
	@TestVisible
	private static Object valorParaCampo(Schema.DescribeFieldResult f, Object v) {
		if (v == null) { return null; }
		String s = String.valueOf(v).trim();
		if (String.isBlank(s)) { return null; }
		Schema.DisplayType t = f.getType();
		try {
			if (t == Schema.DisplayType.DATE) {
				return Date.valueOf(s.left(10));
			}
			if (t == Schema.DisplayType.DATETIME) {
				// Mediodía GMT: el día no cambia por la zona horaria (igual que Crear Póliza).
				return Datetime.newInstanceGmt(Date.valueOf(s.left(10)), Time.newInstance(12, 0, 0, 0));
			}
			if (t == Schema.DisplayType.CURRENCY || t == Schema.DisplayType.DOUBLE || t == Schema.DisplayType.PERCENT) {
				return v instanceof Decimal ? (Decimal) v : parseMonto(s);
			}
			if (t == Schema.DisplayType.INTEGER) {
				Decimal n = v instanceof Decimal ? (Decimal) v : parseMonto(s);
				return n == null ? null : n.intValue();
			}
			if (t == Schema.DisplayType.PICKLIST) {
				for (Schema.PicklistEntry pe : f.getPicklistValues()) {
					if (pe.isActive() && normKey(pe.getValue()) == normKey(s)) { return pe.getValue(); }
				}
				return null;
			}
			if (t == Schema.DisplayType.STRING || t == Schema.DisplayType.TEXTAREA || t == Schema.DisplayType.EMAIL
					|| t == Schema.DisplayType.PHONE || t == Schema.DisplayType.URL) {
				return s.left(f.getLength());
			}
		} catch (Exception e) {
			return null;
		}
		return null;
	}

	/**
	 * @creation date: 17/09/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Orquestador: completa los registros hijos de la póliza (bien, participantes, coberturas,
	 * transacción inicial, fecha de renovación y producer) de forma idempotente. Cada paso se ejecuta por separado
	 * para que un error no detenga a los demás.
	 * @param policyId: Id de la InsurancePolicy
	 * @param opportunityId: Id de la oportunidad origen (si es null se toma de la póliza)
	 * @return Resumen con el resultado o el error de cada paso
	 */
	@AuraEnabled
	public static Map<String, Object> completarPoliza(Id policyId, Id opportunityId) {
		Map<String, Object> resumen = new Map<String, Object>();
		if (policyId == null) {
			throw new AuraHandledException('No se recibió la póliza para completar sus registros.');
		}
		// Resuelve la oportunidad origen si no llega por parámetro.
		Id oppId = opportunityId;
		if (oppId == null) {
			for (InsurancePolicy p : [SELECT SourceOpportunityId FROM InsurancePolicy WHERE Id = :policyId LIMIT 1]) {
				oppId = p.SourceOpportunityId;
			}
		}

		// 1) Bien asegurado. En colectivas de Daños / flotillas: las ubicaciones o vehículos de la cotización aceptada.
		try {
			Map<String, Object> colectivos = crearBienesColectivos(policyId, oppId);
			if (!colectivos.isEmpty()) {
				resumen.putAll(colectivos);
			} else {
				Id ipaId = crearVinculoBien(policyId);
				resumen.put('bien', ipaId != null ? 1 : 0);
			}
		} catch (Exception e) { resumen.put('bienError', msgLimpio(e)); }
		ligarRenovacionBienes(policyId, resumen);

		// 2) Asegurados / participantes (colectiva por OCR + respaldo individual).
		try {
			resumen.put('asegurados', crearParticipantesPoliza(policyId, oppId));
		} catch (Exception e) { resumen.put('aseguradosError', msgLimpio(e)); }

		// 3) Coberturas desde el catálogo del producto y, en colectivas de personas, las de cada categoría cotizada.
		try {
			resumen.put('coberturas', crearCoberturasPoliza(policyId) + crearCoberturasCategorias(policyId));
		} catch (Exception e) { resumen.put('coberturasError', msgLimpio(e)); }

		// 4) Transacción de prima inicial.
		try {
			Id txId = crearTransaccionInicial(policyId);
			resumen.put('transaccion', txId != null ? 1 : 0);
		} catch (Exception e) { resumen.put('transaccionError', msgLimpio(e)); }

		// 5) Fecha de renovación (para los avisos de renovación): se llena con el fin
		//    de vigencia si está vacía.
		try {
			resumen.put('renovacion', llenarFechaRenovacion(policyId) ? 1 : 0);
		} catch (Exception e) { resumen.put('renovacionError', msgLimpio(e)); }

		// 6) Producer (agente) de la oportunidad -> InsurancePolicy.ProducerId.
		try {
			resumen.put('producer', vincularProducer(policyId, oppId) ? 1 : 0);
		} catch (Exception e) { resumen.put('producerError', msgLimpio(e)); }

		return resumen;
	}

	/**
	 * @creation date: 18/09/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Liga el Producer de la oportunidad a la póliza (InsurancePolicy.ProducerId) si la póliza aún no
	 * tiene productor.
	 * @param policyId: Id de la InsurancePolicy
	 * @param opportunityId: Id de la oportunidad origen
	 * @return true si asignó el productor
	 */
	@AuraEnabled
	public static Boolean vincularProducer(Id policyId, Id opportunityId) {
		if (policyId == null || opportunityId == null) { return false; }
		Id prod = null;
		for (Opportunity o : [SELECT Producer__c FROM Opportunity WHERE Id = :opportunityId LIMIT 1]) {
			prod = (Id) o.get('Producer__c');
		}
		if (prod == null) { return false; }
		for (InsurancePolicy p : [SELECT Id, ProducerId FROM InsurancePolicy WHERE Id = :policyId LIMIT 1]) {
			if (p.ProducerId != null) { return false; }
		}
		update new InsurancePolicy(Id = policyId, ProducerId = prod);
		return true;
	}

	/**
	 * @creation date: 17/09/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Llena la fecha de renovación de la póliza (RenewalDate / PlannedRenewalDate) con el fin de
	 * vigencia si están vacías, para habilitar los avisos de renovación.
	 * @param policyId: Id de la InsurancePolicy
	 * @return true si se actualizó alguna fecha
	 */
	@AuraEnabled
	public static Boolean llenarFechaRenovacion(Id policyId) {
		if (policyId == null) { return false; }
		InsurancePolicy p = [
			SELECT Id, ExpirationDate, RenewalDate, PlannedRenewalDate
			FROM InsurancePolicy WHERE Id = :policyId LIMIT 1
		];
		Object exp = p.get('ExpirationDate');
		if (exp == null) { return false; }
		// ExpirationDate puede ser Date o Datetime según el org: se resuelven ambos tipos.
		Date d; Datetime dt;
		if (exp instanceof Datetime) { dt = (Datetime) exp; d = dt.date(); }
		else { d = (Date) exp; dt = Datetime.newInstance(d, Time.newInstance(12, 0, 0, 0)); }

		Boolean cambio = false;
		InsurancePolicy upd = new InsurancePolicy(Id = policyId);
		if (p.PlannedRenewalDate == null) { asignaFechaFlexible(upd, 'PlannedRenewalDate', d, dt); cambio = true; }
		if (p.RenewalDate == null)        { asignaFechaFlexible(upd, 'RenewalDate', d, dt); cambio = true; }
		if (cambio) { update upd; }
		return cambio;
	}

	/**
	 * @creation date: 17/09/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Crea los participantes de la póliza (InsurancePolicyParticipant): en colectivas copia el censo
	 * de asegurados (titulares y dependientes) y los capturados como roles de contacto de la oportunidad; en
	 * individuales usa la persona de la cuenta asegurada.
	 * @param policyId: Id de la InsurancePolicy
	 * @param opportunityId: Id de la oportunidad origen
	 * @return Número de participantes creados
	 */
	@AuraEnabled
	public static Integer crearParticipantesPoliza(Id policyId, Id opportunityId) {
		if (policyId == null) {
			throw new AuraHandledException('No se recibió la póliza para crear sus participantes.');
		}
		InsurancePolicy pol = [
			SELECT Id, NameInsuredId, SourceOpportunityId
			FROM InsurancePolicy WHERE Id = :policyId LIMIT 1
		];
		Id oppId = opportunityId != null ? opportunityId : pol.SourceOpportunityId;

		Integer creados = 0;
		// 1) Colectiva: asegurados del censo (GroupCensusMember) y, si los hay, los capturados como roles de contacto.
		//    No rompe la emisión si falla o si no hay.
		if (oppId != null) {
			try { creados += CensoColectivoController.copiarCensoAPoliza(oppId, policyId); }
			catch (Exception e) { System.debug(LoggingLevel.WARN, 'No se pudo copiar el censo a la póliza: ' + e.getMessage()); }
			try { creados += AseguradosController.copiarAseguradosAPoliza(oppId, policyId); }
			catch (Exception ignore) {}
		}

		// 2) Si ya hay participantes en la póliza, no crear el respaldo.
		Integer total = [SELECT COUNT() FROM InsurancePolicyParticipant WHERE InsurancePolicyId = :policyId];
		if (total > 0) { return creados; }

		// 3) Respaldo individual: participante desde el contacto de la oportunidad o el asegurado.
		Id contactId = null;
		String participante = null;
		if (oppId != null) {
			for (OpportunityContactRole ocr : [
				SELECT ContactId, Contact.Name FROM OpportunityContactRole
				WHERE OpportunityId = :oppId AND ContactId != null
				ORDER BY IsPrimary DESC, Contact.Name LIMIT 1
			]) { contactId = ocr.ContactId; participante = ocr.Contact != null ? ocr.Contact.Name : null; }
		}

		InsurancePolicyParticipant p = new InsurancePolicyParticipant();
		p.InsurancePolicyId = policyId;
		String rol = pickPicklist(InsurancePolicyParticipant.Role.getDescribe(),
			new List<String>{ 'Insured', 'Covered Party', 'Named Insured', 'Asegurado', 'Insured Party', 'Covered' });
		if (String.isNotBlank(rol)) { p.Role = rol; }
		try { p.EffectiveDate = Date.today(); } catch (Exception ignore) {}

		if (contactId != null) {
			p.PrimaryParticipantContactId = contactId;
		} else if (pol.NameInsuredId != null) {
			// NameInsured es Maestro-Detalle a Cuenta (o Contacto según el org).
			Id insuredId = pol.NameInsuredId;
			if (insuredId.getSObjectType() == Account.SObjectType) {
				// Solo una persona es asegurado: la empresa contratante (cuenta de negocio) no se agrega como
				// asegurado; sus asegurados llegan del censo, del PDF o de los movimientos.
				if (!esCuentaPersonal(insuredId)) { return creados; }
				p.PrimaryParticipantAccountId = insuredId;
				for (Account a : [SELECT Name FROM Account WHERE Id = :insuredId LIMIT 1]) { participante = a.Name; }
			} else if (insuredId.getSObjectType() == Contact.SObjectType) {
				p.PrimaryParticipantContactId = insuredId;
				for (Contact c : [SELECT Name FROM Contact WHERE Id = :insuredId LIMIT 1]) { participante = c.Name; }
			}
		}

		// Sin cuenta ni contacto que ligar, no hay participante que crear.
		if (p.PrimaryParticipantContactId == null && p.PrimaryParticipantAccountId == null) {
			return creados;
		}
		if (String.isNotBlank(participante)) { p.ParticipantName = participante.left(255); }
		// Completa Cuenta, Producto y detalle de prima desde la póliza.
		aplicarDatosParticipante(p, policyId, p.PrimaryParticipantAccountId);
		insert p;
		return creados + 1;
	}

	/**
	 * @creation date: 03/12/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Indica si la cuenta es de una persona (cuenta personal); una empresa no es asegurado.
	 * @param accountId: Id de la cuenta
	 * @return true si es cuenta personal
	 */
	@TestVisible
	private static Boolean esCuentaPersonal(Id accountId) {
		if (accountId == null || !Schema.SObjectType.Account.fields.getMap().containsKey('ispersonaccount')) { return false; }
		for (SObject a : Database.query('SELECT IsPersonAccount FROM Account WHERE Id = :accountId LIMIT 1')) {
			return a.get('IsPersonAccount') == true;
		}
		return false;
	}

	/**
	 * @creation date: 17/09/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Crea las coberturas de la póliza (InsurancePolicyCoverage) a partir de las coberturas del
	 * catálogo del producto. Es idempotente.
	 * @param policyId: Id de la InsurancePolicy
	 * @return Número de coberturas creadas
	 */
	@AuraEnabled
	public static Integer crearCoberturasPoliza(Id policyId) {
		if (policyId == null) {
			throw new AuraHandledException('No se recibió la póliza para crear sus coberturas.');
		}
		InsurancePolicy pol = [
			SELECT Id, ProductId, EffectiveDate
			FROM InsurancePolicy WHERE Id = :policyId LIMIT 1
		];
		if (pol.ProductId == null) {
			// Sin producto no se pueden derivar coberturas del catálogo.
			return 0;
		}

		// Coberturas ya presentes en la póliza (idempotencia por tipo y por nombre).
		Set<Id> yaPorTipo = new Set<Id>();
		Set<String> yaPorNombre = new Set<String>();
		for (InsurancePolicyCoverage c : [
			SELECT CoverageTypeId, CoverageName
			FROM InsurancePolicyCoverage WHERE InsurancePolicyId = :policyId
		]) {
			if (c.CoverageTypeId != null) { yaPorTipo.add(c.CoverageTypeId); }
			if (String.isNotBlank(c.CoverageName)) { yaPorNombre.add(c.CoverageName.toLowerCase()); }
		}

		// Bien asegurado de la póliza (para ligar la cobertura, si existe uno).
		Id assetId = bienUnicoDePoliza(policyId);

		List<InsurancePolicyCoverage> nuevas = new List<InsurancePolicyCoverage>();
		// Catálogo de coberturas del producto: ProductCoverage (lo administra Productos y Coberturas).
		for (ProductCoverage pca : [
			SELECT CoverageTypeId, CoverageType.Name, CoverageType.CoverageCode,
				   CoverageType.LimitAmount, CoverageType.DeductibleAmount,
				   CoverageType.PremiumAmount, CoverageType.Description
			FROM ProductCoverage
			WHERE ProductId = :pol.ProductId AND CoverageTypeId != null
		]) {
			String nombre = pca.CoverageType != null ? pca.CoverageType.Name : null;
			if (String.isBlank(nombre)) { continue; }
			// Defensa: no traer placeholders "PENDIENTE" aunque quedara alguno en el catálogo.
			if (nombre.toUpperCase().startsWith('PENDIENTE')) { continue; }
			if (yaPorTipo.contains(pca.CoverageTypeId)) { continue; }
			if (yaPorNombre.contains(nombre.toLowerCase())) { continue; }

			InsurancePolicyCoverage c = new InsurancePolicyCoverage();
			c.InsurancePolicyId = policyId;
			c.CoverageTypeId = pca.CoverageTypeId;
			c.CoverageName = nombre.length() > 255 ? nombre.substring(0, 255) : nombre;
			if (pca.CoverageType != null) {
				if (String.isNotBlank(pca.CoverageType.CoverageCode)) { c.CoverageCode = pca.CoverageType.CoverageCode; }
				if (pca.CoverageType.LimitAmount != null)      { c.LimitAmount = pca.CoverageType.LimitAmount; }
				if (pca.CoverageType.DeductibleAmount != null) { c.DeductibleAmount = pca.CoverageType.DeductibleAmount; }
				if (pca.CoverageType.PremiumAmount != null)    { c.PremiumAmount = pca.CoverageType.PremiumAmount; }
				if (String.isNotBlank(pca.CoverageType.Description)) { c.Description = pca.CoverageType.Description; }
			}
			if (pol.ProductId != null) { c.ProductId = pol.ProductId; }
			if (assetId != null)       { c.InsurancePolicyAssetId = assetId; }
			if (pol.EffectiveDate != null) {
				// EffectiveDate de la cobertura puede ser Date o Datetime según el org.
				asignaFechaFlexible(c, 'EffectiveDate', pol.EffectiveDate.date(), pol.EffectiveDate);
			}
			// Evita duplicados dentro del mismo lote.
			yaPorTipo.add(pca.CoverageTypeId);
			yaPorNombre.add(nombre.toLowerCase());
			nuevas.add(c);
		}
		if (!nuevas.isEmpty()) { insert nuevas; }
		return nuevas.size();
	}

	/**
	 * @creation date: 17/09/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Crea la transacción de prima inicial (InsurancePolicyTransaction) de la póliza. Es idempotente:
	 * si ya tiene una transacción, devuelve la existente.
	 * @param policyId: Id de la InsurancePolicy
	 * @return Id de la transacción creada o existente
	 */
	@AuraEnabled
	public static Id crearTransaccionInicial(Id policyId) {
		if (policyId == null) {
			throw new AuraHandledException('No se recibió la póliza para crear la transacción.');
		}
		// Idempotente: si ya hay transacción, no crea otra.
		for (InsurancePolicyTransaction ex : [
			SELECT Id FROM InsurancePolicyTransaction
			WHERE InsurancePolicyId = :policyId ORDER BY CreatedDate ASC LIMIT 1
		]) { return ex.Id; }

		InsurancePolicy pol = [
			SELECT Id, Name, PremiumAmount, GrossWrittenPremium, TermPremiumAmount, EffectiveDate
			FROM InsurancePolicy WHERE Id = :policyId LIMIT 1
		];
		Decimal monto = pol.TermPremiumAmount != null ? pol.TermPremiumAmount
			: (pol.GrossWrittenPremium != null ? pol.GrossWrittenPremium : pol.PremiumAmount);

		InsurancePolicyTransaction t = new InsurancePolicyTransaction();
		t.InsurancePolicyId = policyId;
		if (monto != null) {
			// TransactionAmount es el importe base; TotalTransactionAmount lo calcula la plataforma.
			t.TransactionAmount = monto;
		}
		// Fecha en ambos tipos: el campo puede ser Date o Datetime según el org.
		Date fechaD = Date.today();
		Datetime fechaDT = Datetime.now();
		if (pol.EffectiveDate != null) { fechaDT = pol.EffectiveDate; fechaD = pol.EffectiveDate.date(); }
		asignaFechaFlexible(t, 'TransactionEffectiveDate', fechaD, fechaDT);
		asignaFechaFlexible(t, 'EffectiveFromDate', fechaD, fechaDT);

		// Picklists resueltos contra el catálogo real del org (evita valores inválidos).
		String tipo = pickPicklist(InsurancePolicyTransaction.Type.getDescribe(),
			new List<String>{ 'New Business', 'Issuance', 'Premium', 'New', 'Nueva', 'Emision', 'Emisión' });
		if (String.isNotBlank(tipo)) { t.Type = tipo; }
		String estatus = pickPicklist(InsurancePolicyTransaction.Status.getDescribe(),
			new List<String>{ 'Posted', 'Active', 'Completed', 'Approved', 'Draft', 'Pending' });
		if (String.isNotBlank(estatus)) { t.Status = estatus; }
		// Category y Name pueden ser autonumérico o restringidos: se asignan a prueba de fallos.
		try { t.put('Name', ('Prima inicial - ' + (pol.Name != null ? pol.Name : '')).left(80)); } catch (Exception ignore) {}

		insert t;
		return t.Id;
	}

	/**
	 * @creation date: 17/09/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Wrapper con los registros hijos de la póliza (coberturas, participantes, bienes y transacciones)
	 * para la vista de solo lectura del LWC policyCreator.
	 */
	public class RegistrosPoliza {
		@AuraEnabled public List<CoberturaRow> coberturas = new List<CoberturaRow>();
		@AuraEnabled public List<ParticipanteRow> participantes = new List<ParticipanteRow>();
		@AuraEnabled public List<BienRow> bienes = new List<BienRow>();
		@AuraEnabled public List<TransaccionRow> transacciones = new List<TransaccionRow>();
		@AuraEnabled public List<ArchivoRow> archivos = new List<ArchivoRow>();
	}
	/**
	 * @creation date: 31/10/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Archivo adjunto a la póliza (ContentDocument) para la vista de la póliza.
	 */
	public class ArchivoRow {
		@AuraEnabled public Id id;
		@AuraEnabled public String nombre;
		@AuraEnabled public String extension;
		@AuraEnabled public Integer tamano;
	}
	/**
	 * @creation date: 17/09/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Renglón de cobertura para la vista de la póliza: nombre, suma, deducible, prima y sus textos tal
	 * cual vienen en la póliza.
	 */
	public class CoberturaRow {
		@AuraEnabled public Id id;
		@AuraEnabled public String nombre;
		@AuraEnabled public Decimal suma;
		@AuraEnabled public Decimal deducible;
		@AuraEnabled public Decimal prima;
		// Texto tal cual aparece en la póliza (ej. "5 %", "AMPARADA", "50 UMAS").
		@AuraEnabled public String sumaTexto;
		@AuraEnabled public String deducibleTexto;
	}
	/**
	 * @creation date: 17/09/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Renglón de participante para la vista de la póliza: nombre, rol, parentesco y, en beneficiarios,
	 * porcentaje y tipo de beneficio.
	 */
	public class ParticipanteRow {
		@AuraEnabled public Id id;
		@AuraEnabled public String nombre;
		@AuraEnabled public String rol;
		@AuraEnabled public String relacion;
		// Beneficiarios: porcentaje asignado y tipo de beneficio (por muerte / supervivencia).
		@AuraEnabled public Decimal porcentaje;
		@AuraEnabled public String tipoBeneficio;
	}
	/**
	 * @creation date: 17/09/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Renglón de bien asegurado (InsurancePolicyAsset) para la vista de la póliza.
	 */
	public class BienRow {
		@AuraEnabled public Id id;
		@AuraEnabled public String nombre;
		@AuraEnabled public Boolean activo;
		@AuraEnabled public Decimal prima;
	}
	/**
	 * @creation date: 17/09/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Renglón de transacción de la póliza (InsurancePolicyTransaction) para la vista de la póliza.
	 */
	public class TransaccionRow {
		@AuraEnabled public Id id;
		@AuraEnabled public String nombre;
		@AuraEnabled public String tipo;
		@AuraEnabled public String estatus;
		@AuraEnabled public Decimal monto;
		@AuraEnabled public Datetime fecha;
	}

	/**
	 * @creation date: 17/09/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Devuelve los registros hijos de la póliza (coberturas, participantes, bien asegurado,
	 * transacciones y archivos adjuntos) para mostrarlos en la vista de la póliza.
	 * @param policyId: Id de la InsurancePolicy
	 * @return Wrapper con las listas (vacías si no hay registros)
	 */
	@AuraEnabled(cacheable=false)
	public static RegistrosPoliza getRegistrosPoliza(Id policyId) {
		RegistrosPoliza out = new RegistrosPoliza();
		if (policyId == null) { return out; }
		try {
			for (InsurancePolicyCoverage c : [
				SELECT Id, CoverageName, LimitAmount, DeductibleAmount, PremiumAmount, Description
				FROM InsurancePolicyCoverage WHERE InsurancePolicyId = :policyId
				ORDER BY CoverageName
			]) {
				CoberturaRow r = new CoberturaRow();
				r.id = c.Id; r.nombre = c.CoverageName;
				r.suma = c.LimitAmount; r.deducible = c.DeductibleAmount; r.prima = c.PremiumAmount;
				r.sumaTexto = valorDeDescripcion(c.Description, 'Suma asegurada');
				r.deducibleTexto = valorDeDescripcion(c.Description, 'Deducible');
				out.coberturas.add(r);
			}
			for (InsurancePolicyParticipant p : [
				SELECT Id, ParticipantName, Role, RelationshipToInsured, BeneficiarySharePercentage, ParticipantCode
				FROM InsurancePolicyParticipant WHERE InsurancePolicyId = :policyId
				ORDER BY ParticipantCode NULLS FIRST, ParticipantName
			]) {
				ParticipanteRow r = new ParticipanteRow();
				r.id = p.Id; r.nombre = p.ParticipantName;
				r.rol = p.Role; r.relacion = p.RelationshipToInsured;
				r.porcentaje = p.BeneficiarySharePercentage;
				r.tipoBeneficio = p.ParticipantCode == 'BEN-MUERTE' ? 'Por muerte'
					: (p.ParticipantCode == 'BEN-SUPERVIVENCIA' ? 'Por supervivencia' : null);
				out.participantes.add(r);
			}
			for (InsurancePolicyAsset a : [
				SELECT Id, AssetName, IsActive, StandardPremiumAmount
				FROM InsurancePolicyAsset WHERE InsurancePolicyId = :policyId
				ORDER BY AssetName
			]) {
				BienRow r = new BienRow();
				r.id = a.Id; r.nombre = a.AssetName;
				r.activo = a.IsActive; r.prima = a.StandardPremiumAmount;
				out.bienes.add(r);
			}
			for (InsurancePolicyTransaction t : [
				SELECT Id, Name, Type, Status, TransactionAmount, TransactionEffectiveDate
				FROM InsurancePolicyTransaction WHERE InsurancePolicyId = :policyId
				ORDER BY TransactionEffectiveDate DESC NULLS LAST
			]) {
				TransaccionRow r = new TransaccionRow();
				r.id = t.Id; r.nombre = t.Name; r.tipo = t.Type; r.estatus = t.Status;
				r.monto = t.TransactionAmount; r.fecha = t.TransactionEffectiveDate;
				out.transacciones.add(r);
			}
			for (ContentDocumentLink l : [
				SELECT ContentDocumentId, ContentDocument.Title, ContentDocument.FileExtension, ContentDocument.ContentSize
				FROM ContentDocumentLink WHERE LinkedEntityId = :policyId
				ORDER BY ContentDocument.CreatedDate ASC
			]) {
				ArchivoRow r = new ArchivoRow();
				r.id = l.ContentDocumentId; r.nombre = l.ContentDocument.Title;
				r.extension = l.ContentDocument.FileExtension; r.tamano = l.ContentDocument.ContentSize;
				out.archivos.add(r);
			}
		} catch (Exception e) {
			// No romper la vista: si un objeto no está accesible, se devuelve lo que sí se pudo.
		}
		return out;
	}

	/**
	 * @creation date: 17/09/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Asigna una fecha al campo con el tipo correcto según el org (Date o Datetime).
	 * @param rec: Registro a modificar
	 * @param field: API name del campo
	 * @param d: Valor como fecha
	 * @param dt: Valor como fecha/hora
	 * @return void
	 */
	private static void asignaFechaFlexible(SObject rec, String field, Date d, Datetime dt) {
		try {
			Schema.SObjectField f = rec.getSObjectType().getDescribe().fields.getMap().get(field);
			if (f == null) { return; }
			if (f.getDescribe().getType() == Schema.DisplayType.DATETIME) {
				rec.put(field, dt);
			} else {
				rec.put(field, d);
			}
		} catch (Exception ignore) {}
	}

	/**
	 * @creation date: 17/09/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Devuelve el primer valor activo del picklist que coincida con alguno de los candidatos (sin
	 * importar mayúsculas).
	 * @param f: Describe del campo picklist
	 * @param candidatos: Valores aceptables en orden de preferencia
	 * @return Valor del picklist encontrado; null si ninguno existe
	 */
	private static String pickPicklist(Schema.DescribeFieldResult f, List<String> candidatos) {
		if (f == null) { return null; }
		Set<String> activos = new Set<String>();
		for (Schema.PicklistEntry pe : f.getPicklistValues()) {
			if (pe.isActive()) { activos.add(pe.getValue()); }
		}
		for (String cand : candidatos) {
			for (String a : activos) {
				if (a.equalsIgnoreCase(cand)) { return a; }
			}
		}
		return null;
	}

	/**
	 * @creation date: 17/09/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Arma un mensaje de error legible: el primer mensaje DML si la excepción es de DML, o el mensaje
	 * general.
	 * @param e: Excepción capturada
	 * @return Mensaje para mostrar al usuario
	 */
	private static String msgLimpio(Exception e) {
		if (e instanceof DmlException && ((DmlException) e).getNumDml() > 0) {
			return ((DmlException) e).getDmlMessage(0);
		}
		return e.getMessage();
	}

	/**
	 * @creation date: 18/09/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Guarda en la póliza los datos del PDF analizado: completa la cuenta, el vehículo, el bien, los
	 * participantes, los beneficiarios (y su grupo familiar), las coberturas con suma/deducible/prima, la
	 * transacción inicial, la fecha de renovación y el producer. Cada paso es independiente.
	 * @param policyId: Id de la InsurancePolicy
	 * @param opportunityId: Id de la oportunidad origen (opcional)
	 * @param datosJson: JSON con los datos extraídos del PDF por la IA
	 * @return Resumen con el resultado o el error de cada paso
	 */
	@AuraEnabled
	public static Map<String, Object> guardarDatosPolizaDesdePdf(Id policyId, Id opportunityId, String datosJson) {
		Map<String, Object> resumen = new Map<String, Object>();
		if (policyId == null) {
			throw new AuraHandledException('No se recibió la póliza para guardar sus datos.');
		}
		Map<String, Object> d = String.isBlank(datosJson)
			? new Map<String, Object>()
			: (Map<String, Object>) JSON.deserializeUntyped(datosJson);

		InsurancePolicy pol = [
			SELECT Id, NameInsuredId, SourceOpportunityId, Ramo__c, ProductId, Aseguradora__c
			FROM InsurancePolicy WHERE Id = :policyId LIMIT 1
		];
		Id oppId = opportunityId != null ? opportunityId : pol.SourceOpportunityId;
		// Póliza sin producto (carga masiva, póliza que ya existía o cotización sin producto): el igual al plan del
		// PDF o el de mayor semejanza. Va antes de las coberturas, que salen del catálogo del producto.
		if (pol.ProductId == null && String.valueOf(d.get(SIN_CARATULA)) != 'true') {
			try {
				Id producto = ProductoPorSemejanza.buscar(pol.Aseguradora__c,
					String.isNotBlank(pol.Ramo__c) ? pol.Ramo__c : strOf(d.get('ramo')), d, null);
				if (producto != null) {
					update new InsurancePolicy(Id = policyId, ProductId = producto);
					pol.ProductId = producto;
					resumen.put('producto', 1);
				}
			} catch (Exception e) { resumen.put('productoError', msgLimpio(e)); }
		}
		Id accountId = resolverCuentaDePoliza(pol);
		// Daños / Empresarial: cada ubicación (inciso) es un bien del cliente; los "asegurados adicionales" del endoso
		// no se crean como participantes.
		String ramoKey = normKey(pol.Ramo__c);
		// Emisión de colectivos con varios archivos: los datos pueden venir solo de Excel (censo, flotilla o
		// ubicaciones) sin la carátula; en ese caso se omiten los pasos que dependen del PDF de la póliza.
		Boolean sinCaratula = String.valueOf(d.get(SIN_CARATULA)) == 'true';
		Boolean ubicacionesDeArchivo = String.valueOf(d.get(UBICACIONES_ARCHIVO)) == 'true';
		Boolean vehiculosDeArchivo = String.valueOf(d.get(VEHICULOS_ARCHIVO)) == 'true';
		Boolean esDanos = ramoKey.contains('dano') || ramoKey.contains('empresarial') || ubicacionesDeArchivo;
		List<Object> ubicaciones = (esDanos && d.get('ubicaciones') instanceof List<Object>)
			? (List<Object>) d.get('ubicaciones') : new List<Object>();
		// Flotilla / colectiva de autos: cada vehículo (inciso) es un bien del cliente con su inciso de flotilla.
		List<Object> vehiculos = ((!esDanos || vehiculosDeArchivo) && d.get('vehiculos') instanceof List<Object>)
			? (List<Object>) d.get('vehiculos') : new List<Object>();
		Boolean esFlotilla = vehiculos.size() > 1 || (vehiculosDeArchivo && !vehiculos.isEmpty());
		Map<String, Object> bienesColectivos = new Map<String, Object>();

		// 0) Completa los campos vacíos de la Cuenta (RFC, dirección, teléfono) con el PDF.
		if (!sinCaratula) {
			try { completarCuentaDesdePdf(accountId, d); resumen.put('cuenta', 1); }
			catch (Exception e) { resumen.put('cuentaError', msgLimpio(e)); }
		}

		// 1) Bien del cliente (CustomerProperty) con los datos reales del PDF: el vehículo en Autos o el bien
		//    asegurado (mascota, inmueble, persona...) en los demás ramos.
		//    En Daños con ubicaciones: un CustomerProperty y un bien de póliza por ubicación.
		if (!ubicaciones.isEmpty()) {
			try { resumen.put('ubicaciones', guardarUbicacionesDesdePdf(policyId, accountId, ubicaciones)); }
			catch (Exception e) { resumen.put('ubicacionesError', msgLimpio(e)); }
		} else if (esFlotilla) {
			try { resumen.put('vehiculos', guardarVehiculosDesdePdf(policyId, accountId, oppId, vehiculos)); }
			catch (Exception e) { resumen.put('vehiculosError', msgLimpio(e)); }
		} else {
			// Colectiva de Daños / flotilla cuyo PDF no trae las ubicaciones o los vehículos: los de la cotización aceptada.
			try { bienesColectivos = crearBienesColectivos(policyId, oppId); resumen.putAll(bienesColectivos); }
			catch (Exception e) { resumen.put('bienesError', msgLimpio(e)); }
		}
		// Sin carátula no hay bien individual que leer (solo se complementan censo, flotilla o ubicaciones).
		if (!sinCaratula && ubicaciones.isEmpty() && !esFlotilla && bienesColectivos.isEmpty()) {
			Id customerPropertyId = null;
			try { customerPropertyId = guardarBienDesdePdf(policyId, accountId, d); resumen.put('vehiculo', 1); }
			catch (Exception e) { resumen.put('vehiculoError', msgLimpio(e)); }

			// 2) Bien de póliza (liga el CustomerProperty a la póliza).
			try { crearVinculoBien(policyId, customerPropertyId); resumen.put('bien', 1); }
			catch (Exception e) { resumen.put('bienError', msgLimpio(e)); }
		}
		ligarRenovacionBienes(policyId, resumen);

		// 3) Participante = la PERSONA asegurada del PDF (ej. Rosa Margarita), como Contacto
		//    bajo la cuenta principal (ej. CASTEMON). Si el PDF no trae persona, se cae al
		//    participante de la cuenta.
		try {
			// Si la persona del PDF no se puede crear (ej. regla de duplicados del contacto), el censo se copia igual.
			Integer n = 0;
			if (!sinCaratula) {
				try { n = crearParticipanteDesdePdf(policyId, accountId, d); }
				catch (Exception e) { resumen.put('aseguradoPdfError', msgLimpio(e)); }
			}
			// Colectiva de personas: todo el censo de la oportunidad, aunque el PDF traiga a una persona (se completa,
			// no se duplica).
			if (!esDanos && !esFlotilla && bienesColectivos.isEmpty() && oppId != null) {
				try { n += CensoColectivoController.copiarCensoAPoliza(oppId, policyId); }
				catch (Exception e) { System.debug(LoggingLevel.WARN, 'No se pudo copiar el censo a la póliza: ' + e.getMessage()); }
			}
			// Solo si la póliza quedó SIN participantes se usa el respaldo (catálogo/OCR).
			// Si crearParticipanteDesdePdf no creó porque ya existía, NO se agrega otro.
			if (n == 0) {
				Integer yaHay = [SELECT COUNT() FROM InsurancePolicyParticipant WHERE InsurancePolicyId = :policyId];
				if (yaHay == 0) { n = crearParticipantesPoliza(policyId, oppId); }
			}
			// Los demás asegurados del PDF (otro titular, cónyuge, dependientes). En Daños y flotillas no aplica.
			if (!esDanos && !esFlotilla && bienesColectivos.isEmpty()) { n += crearAseguradosAdicionalesDesdePdf(policyId, accountId, d); }
			resumen.put('asegurados', n);
		} catch (Exception e) { resumen.put('aseguradosError', msgLimpio(e)); }

		// 3b) Beneficiarios (cualquier ramo que los traiga): designación de beneficiarios del PDF.
		try { resumen.put('beneficiarios', crearBeneficiariosDesdePdf(policyId, accountId, d)); }
		catch (Exception e) { resumen.put('beneficiariosError', msgLimpio(e)); }

		// 3c) Grupo familiar del titular: agrega a los beneficiarios como miembros y crea las
		//     relaciones de parentesco entre contactos (ambos sentidos).
		try { resumen.put('grupo', vincularBeneficiariosAGrupo(policyId)); }
		catch (Exception e) { resumen.put('grupoError', msgLimpio(e)); }

		// 4) Coberturas: primero desde el PDF (suma/deducible). Si el PDF no trae coberturas
		//    reales (p.ej. Vida, donde solo aparecen secciones como "TITULAR"), se usan las
		//    coberturas del CATÁLOGO del producto.
		try {
			Integer nc = crearCoberturasDesdePdf(policyId, d);
			// Al reprocesar, si la póliza ya tiene coberturas no se agregan las del catálogo.
			if (nc == 0 && [SELECT COUNT() FROM InsurancePolicyCoverage WHERE InsurancePolicyId = :policyId] == 0) {
				nc = crearCoberturasPoliza(policyId);
			}
			nc += crearCoberturasCategorias(policyId);
			resumen.put('coberturas', nc);
		}
		catch (Exception e) { resumen.put('coberturasError', msgLimpio(e)); }

		// 5) Transacción de prima inicial.
		try { Id tx = crearTransaccionInicial(policyId); resumen.put('transaccion', tx != null ? 1 : 0); }
		catch (Exception e) { resumen.put('transaccionError', msgLimpio(e)); }

		// 6) Fecha de renovación (para avisos).
		try { resumen.put('renovacion', llenarFechaRenovacion(policyId) ? 1 : 0); }
		catch (Exception e) { resumen.put('renovacionError', msgLimpio(e)); }

		// 7) Producer (agente) -> InsurancePolicy.ProducerId.
		try { resumen.put('producer', vincularProducer(policyId, oppId) ? 1 : 0); }
		catch (Exception e) { resumen.put('producerError', msgLimpio(e)); }

		return resumen;
	}

	/**
	 * @creation date: 30/09/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Crea los beneficiarios de la póliza (cualquier ramo que los traiga) como participantes con rol
	 * Beneficiario, su porcentaje, su parentesco y el tipo de beneficio en ParticipantCode. "EL MISMO" se resuelve
	 * al titular y, si ya es participante, se le agrega el rol en el mismo registro. Es idempotente.
	 * @param policyId: Id de la InsurancePolicy
	 * @param accountId: Id de la cuenta del asegurado
	 * @param d: Datos del PDF con el arreglo "beneficiarios"
	 * @return Número de beneficiarios creados o actualizados
	 */
	@TestVisible
	private static Integer crearBeneficiariosDesdePdf(Id policyId, Id accountId, Map<String, Object> d) {
		Object bensO = d.get('beneficiarios');
		if (!(bensO instanceof List<Object>) || ((List<Object>) bensO).isEmpty()) { return 0; }
		InsurancePolicy pol = [
			SELECT Id, ProductId, NameInsuredId, SourceOpportunityId
			FROM InsurancePolicy WHERE Id = :policyId LIMIT 1
		];
		Id acc = accountId != null ? accountId : resolverCuentaDePoliza(pol);
		String titular = nombreTitular(d);
		String rolBen = pickPicklist(InsurancePolicyParticipant.Role.getDescribe(),
			new List<String>{ 'Beneficiary', 'Beneficiario', 'Primary Beneficiary', 'Beneficiario Principal' });
		Schema.DescribeFieldResult relDesc = InsurancePolicyParticipant.RelationshipToInsured.getDescribe();

		Set<String> ya = new Set<String>();
		// Participantes existentes por nombre (ej. el asegurado): si también es beneficiario se
		// actualiza ESE registro con ambos roles en lugar de crear otro.
		Map<String, InsurancePolicyParticipant> porNombre = new Map<String, InsurancePolicyParticipant>();
		for (InsurancePolicyParticipant p : [
			SELECT Id, ParticipantName, ParticipantCode, Role, RelationshipToInsured, BeneficiarySharePercentage,
				FechaNacimiento__c, Identificacion__c
			FROM InsurancePolicyParticipant WHERE InsurancePolicyId = :policyId
		]) {
			ya.add(llaveBeneficiario(p.ParticipantName, p.ParticipantCode));
			String kn = llaveBeneficiario(p.ParticipantName, null);
			if (!porNombre.containsKey(kn)) { porNombre.put(kn, p); }
		}

		List<InsurancePolicyParticipant> nuevos = new List<InsurancePolicyParticipant>();
		Map<Id, InsurancePolicyParticipant> actualizados = new Map<Id, InsurancePolicyParticipant>();
		for (Object o : (List<Object>) bensO) {
			if (!(o instanceof Map<String, Object>)) { continue; }
			Map<String, Object> b = (Map<String, Object>) o;
			String nombre = strOf(b.get('nombre'));
			String parentesco = strOf(b.get('parentesco'));
			// "EL MISMO" (en nombre o parentesco) = el titular de la póliza.
			if (esElMismo(nombre) || esElMismo(parentesco)) {
				if (String.isNotBlank(titular)) { nombre = titular; }
				parentesco = 'EL MISMO';
			}
			if (String.isBlank(nombre) || esElMismo(nombre)) { continue; }
			String codigo = codigoBeneficio(strOf(b.get('tipo')));
			String llave = llaveBeneficiario(nombre, codigo);
			InsurancePolicyParticipant ex = porNombre.get(llaveBeneficiario(nombre, null));
			// Si ya existe, se completan su fecha de nacimiento e identificación.
			if (ex != null && aplicarDatosPersona(ex, b, null)) { actualizados.put(ex.Id, ex); }
			if (ya.contains(llave)) { continue; }
			ya.add(llave);
			Decimal pct = parseMonto(strOf(b.get('porcentaje')));
			String rel = parentescoPicklist(relDesc, parentesco);

			// Ya es participante (ej. el asegurado) y aún no tiene un beneficio asignado:
			// se le agrega el rol Beneficiario (Role es selección múltiple) en el MISMO registro.
			if (ex != null && String.isBlank(ex.ParticipantCode)) {
				ex.Role = agregarRol(ex.Role, rolBen);
				ex.ParticipantCode = codigo;
				if (pct != null) { ex.BeneficiarySharePercentage = pct; }
				if (String.isNotBlank(rel) && String.isBlank(ex.RelationshipToInsured)) { ex.RelationshipToInsured = rel; }
				actualizados.put(ex.Id, ex);
				continue;
			}

			InsurancePolicyParticipant p = new InsurancePolicyParticipant();
			p.InsurancePolicyId = policyId;
			p.ParticipantName = nombre.normalizeSpace().left(255);
			p.ParticipantCode = codigo;
			if (String.isNotBlank(rolBen)) { p.Role = rolBen; }
			if (pct != null) { p.BeneficiarySharePercentage = pct; }
			if (String.isNotBlank(rel)) { p.RelationshipToInsured = rel; }
			if (acc != null) { p.PrimaryParticipantAccountId = acc; }
			if (pol.ProductId != null) { p.ProductId = pol.ProductId; }
			try { p.IsActiveParticipant = true; } catch (Exception ignore) {}
			try { p.EffectiveDate = Date.today(); } catch (Exception ignore) {}
			aplicarDatosPersona(p, b, null);
			nuevos.add(p);
		}
		if (!nuevos.isEmpty()) { insert nuevos; }
		if (!actualizados.isEmpty()) { update actualizados.values(); }
		return nuevos.size() + actualizados.size();
	}

	/**
	 * @creation date: 27/10/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Completa la fecha de nacimiento y la identificación del participante con los datos de la persona
	 * en el PDF. Solo llena lo vacío: no sobrescribe lo ya capturado.
	 * @param p: Participante a completar
	 * @param persona: Datos de la persona en el PDF ("fechaNacimiento", "identificacion"); puede ser null
	 * @param identificacionRespaldo: Identificación a usar si la persona no trae una (ej. RFC del contratante)
	 * @return true si se cambió algún dato
	 */
	@TestVisible
	private static Boolean aplicarDatosPersona(InsurancePolicyParticipant p, Map<String, Object> persona, String identificacionRespaldo) {
		Boolean cambio = false;
		Date fecha = persona == null ? null : parseFecha(strOf(persona.get('fechaNacimiento')));
		if (fecha != null && p.FechaNacimiento__c == null) { p.FechaNacimiento__c = fecha; cambio = true; }
		String ident = persona == null ? null : strOf(persona.get('identificacion'));
		if (String.isBlank(ident) && persona != null) { ident = strOf(persona.get('rfc')); }
		if (String.isBlank(ident)) { ident = identificacionRespaldo; }
		if (String.isNotBlank(ident) && String.isBlank(p.Identificacion__c)) {
			p.Identificacion__c = ident.deleteWhitespace().toUpperCase().left(50);
			cambio = true;
		}
		return cambio;
	}

	/**
	 * @creation date: 27/10/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Convierte una fecha del PDF a Date: "AAAA-MM-DD" o "DD/MM/AAAA" (también con guiones).
	 * @param v: Fecha en texto
	 * @return Fecha; null si no es válida
	 */
	@TestVisible
	private static Date parseFecha(String v) {
		if (String.isBlank(v)) { return null; }
		try {
			Matcher iso = Pattern.compile('(\\d{4})-(\\d{1,2})-(\\d{1,2})').matcher(v);
			if (iso.find()) {
				return Date.newInstance(Integer.valueOf(iso.group(1)), Integer.valueOf(iso.group(2)), Integer.valueOf(iso.group(3)));
			}
			Matcher mx = Pattern.compile('(\\d{1,2})[/-](\\d{1,2})[/-](\\d{4})').matcher(v);
			if (mx.find()) {
				return Date.newInstance(Integer.valueOf(mx.group(3)), Integer.valueOf(mx.group(2)), Integer.valueOf(mx.group(1)));
			}
		} catch (Exception e) {}
		return null;
	}

	/**
	 * @creation date: 30/09/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Agrega un rol a la selección múltiple Role sin repetirlo ("Asegurado" →
	 * "Asegurado;Beneficiario").
	 * @param actuales: Roles actuales separados por ";"
	 * @param rol: Rol a agregar
	 * @return Roles resultantes
	 */
	@TestVisible
	private static String agregarRol(String actuales, String rol) {
		if (String.isBlank(rol)) { return actuales; }
		List<String> roles = String.isBlank(actuales) ? new List<String>() : actuales.split(';');
		for (String r : roles) { if (r.trim().equalsIgnoreCase(rol)) { return actuales; } }
		roles.add(rol);
		return String.join(roles, ';');
	}

	/**
	 * @creation date: 30/09/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Obtiene el valor del picklist RelationshipToInsured para el parentesco impreso: primero el valor
	 * tal cual (sin mayúsculas ni acentos) y después sus sinónimos.
	 * @param f: Describe del campo RelationshipToInsured
	 * @param parentesco: Parentesco tal como viene en el PDF
	 * @return Valor del picklist; null si no hay equivalente
	 */
	@TestVisible
	private static String parentescoPicklist(Schema.DescribeFieldResult f, String parentesco) {
		if (f == null || String.isBlank(parentesco)) { return null; }
		Map<String, String> activos = new Map<String, String>();
		for (Schema.PicklistEntry pe : f.getPicklistValues()) {
			if (pe.isActive()) { activos.put(normKey(pe.getValue()).normalizeSpace(), pe.getValue()); }
		}
		for (String cand : candidatosParentesco(parentesco)) {
			String k = normKey(cand).normalizeSpace();
			if (activos.containsKey(k)) { return activos.get(k); }
		}
		return null;
	}

	/**
	 * @creation date: 30/09/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Obtiene el nombre del titular o asegurado principal del PDF (para resolver "EL MISMO").
	 * @param d: Datos del PDF
	 * @return Nombre del titular; null si no viene
	 */
	private static String nombreTitular(Map<String, Object> d) {
		List<String> candidatos = new List<String>{ strOf(d.get('titular')) };
		if (d.get('asegurado') instanceof Map<String, Object>) {
			candidatos.add(strOf(((Map<String, Object>) d.get('asegurado')).get('nombre')));
		}
		candidatos.add(strOf(d.get('aseguradoNombre')));
		if (d.get('contratante') instanceof Map<String, Object>) {
			candidatos.add(strOf(((Map<String, Object>) d.get('contratante')).get('nombre')));
		}
		for (String c : candidatos) { if (String.isNotBlank(c)) { return c; } }
		return null;
	}

	/**
	 * @creation date: 30/09/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Indica si el texto se refiere al propio titular ("EL MISMO", "TITULAR", "EL ASEGURADO"…).
	 * @param v: Texto del nombre o parentesco
	 * @return true si se refiere al titular
	 */
	@TestVisible
	private static Boolean esElMismo(String v) {
		if (String.isBlank(v)) { return false; }
		Set<String> mismo = new Set<String>{ 'el mismo', 'la misma', 'mismo', 'misma', 'titular', 'el titular', 'el asegurado', 'la asegurada' };
		return mismo.contains(normKey(v).normalizeSpace());
	}

	/**
	 * @creation date: 30/09/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Convierte el tipo de beneficio en código: BEN-MUERTE, BEN-SUPERVIVENCIA o BEN.
	 * @param tipo: Tipo de beneficio impreso
	 * @return Código del beneficio
	 */
	@TestVisible
	private static String codigoBeneficio(String tipo) {
		String t = normKey(tipo == null ? '' : tipo);
		if (t.contains('superviv')) { return 'BEN-SUPERVIVENCIA'; }
		if (t.contains('muerte') || t.contains('fallec') || t.contains('deceso')) { return 'BEN-MUERTE'; }
		return 'BEN';
	}

	/**
	 * @creation date: 30/09/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Arma la llave de un beneficiario (nombre normalizado + código de beneficio) para no duplicarlo.
	 * @param nombre: Nombre del beneficiario
	 * @param codigo: Código del beneficio (puede ser null)
	 * @return Llave de comparación
	 */
	private static String llaveBeneficiario(String nombre, String codigo) {
		return normKey(nombre == null ? '' : nombre).normalizeSpace() + '|' + (codigo == null ? '' : codigo);
	}

	/**
	 * @creation date: 30/09/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Lista los valores candidatos del picklist RelationshipToInsured para el parentesco impreso: el
	 * valor literal, sus sinónimos en español y equivalentes en inglés.
	 * @param parentesco: Parentesco tal como viene en el PDF
	 * @return Candidatos en orden de preferencia
	 */
	@TestVisible
	private static List<String> candidatosParentesco(String parentesco) {
		String p = normKey(parentesco == null ? '' : parentesco).normalizeSpace();
		// 1) El parentesco tal cual viene impreso (ej. HERMANO, TIA, SOBRINA, CUÑADO).
		List<String> c = new List<String>{ p };
		// 2) Sinónimos hacia los valores del picklist (en español y con género) y, como respaldo,
		//    los equivalentes en inglés de otras configuraciones.
		if (p.contains('mismo') || p.contains('titular')) { c.addAll(new List<String>{ 'El mismo', 'Self', 'Insured' }); }
		else if (p.contains('mama') || p == 'madre') { c.addAll(new List<String>{ 'Madre', 'Mother', 'Parent' }); }
		else if (p.contains('papa') || p == 'padre') { c.addAll(new List<String>{ 'Padre', 'Father', 'Parent' }); }
		// Ex cónyuge: el catálogo tiene «Ex marido» / «Ex mujer».
		else if (p.startsWith('ex ') && (p.contains('espos') || p.contains('marido') || p.contains('mujer') || p.contains('conyug'))) {
			c.addAll(p.contains('esposa') || p.contains('mujer') ? new List<String>{ 'Ex mujer' } : new List<String>{ 'Ex marido' });
		}
		// Cónyuge (esposo, esposa, marido, mujer, concubino, pareja): siempre «Conyugue», nunca Marido / Mujer.
		else if (p.contains('espos') || p.contains('marido') || p == 'mujer' || p.contains('concubin') || p.contains('conyug') || p.contains('pareja')) {
			c = new List<String>{ CensoColectivoController.CONYUGE, 'Cónyuge', 'Spouse', 'Partner' };
		}
		else if (p.contains('hija')) { c.addAll(new List<String>{ 'Hija', 'Daughter', 'Child' }); }
		else if (p.contains('hijo')) { c.addAll(new List<String>{ 'Hijo', 'Son', 'Child' }); }
		else if (p.contains('hermana')) { c.addAll(new List<String>{ 'Hermana', 'Sister', 'Sibling' }); }
		else if (p.contains('hermano')) { c.addAll(new List<String>{ 'Hermano', 'Brother', 'Sibling' }); }
		else if (p.contains('abuela')) { c.addAll(new List<String>{ 'Abuela', 'Grandmother', 'Grandparent' }); }
		else if (p.contains('abuelo')) { c.addAll(new List<String>{ 'Abuelo', 'Grandfather', 'Grandparent' }); }
		else if (p.contains('nieta')) { c.addAll(new List<String>{ 'Nieta', 'Granddaughter', 'Grandchild' }); }
		else if (p.contains('nieto')) { c.addAll(new List<String>{ 'Nieto', 'Grandson', 'Grandchild' }); }
		c.addAll(new List<String>{ 'Otro', 'Other', 'Ninguno', 'None' });
		return c;
	}

	/**
	 * @creation date: 01/10/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Agrega a los beneficiarios de la póliza al grupo familiar del titular: crea o reutiliza el grupo
	 * (cuenta + PartyRelationshipGroup), crea los contactos de los beneficiarios, sus membresías con función y las
	 * relaciones de parentesco en ambos sentidos. Es idempotente. Si el org no tiene habilitada la afiliación a
	 * grupos (PartyRelationshipGroup, ContactContactRelation, PartyRoleRelation) no hace nada: esos objetos se usan
	 * de forma dinámica para que la clase compile en cualquier org.
	 * @param policyId: Id de la InsurancePolicy
	 * @return Número de beneficiarios vinculados al grupo (0 si el org no tiene afiliación a grupos)
	 */
	@AuraEnabled
	public static Integer vincularBeneficiariosAGrupo(Id policyId) {
		if (policyId == null || !hayAfiliacionAGrupos()) { return 0; }
		InsurancePolicy pol = [
			SELECT Id, NameInsuredId, NameInsured.IsPersonAccount, NameInsured.PersonContactId
			FROM InsurancePolicy WHERE Id = :policyId LIMIT 1
		];
		List<InsurancePolicyParticipant> parts = [
			SELECT Id, ParticipantName, Role, RelationshipToInsured, ParticipantCode, PrimaryParticipantContactId
			FROM InsurancePolicyParticipant WHERE InsurancePolicyId = :policyId
		];

		// Titular: el participante asegurado con contacto; si no, la persona de la cuenta asegurada.
		Id titularId = null;
		String titularNombre = null;
		for (InsurancePolicyParticipant p : parts) {
			if (p.PrimaryParticipantContactId != null && String.isNotBlank(p.Role) && p.Role.contains('Asegurado')) {
				titularId = p.PrimaryParticipantContactId; titularNombre = p.ParticipantName; break;
			}
		}
		if (titularId == null && pol.NameInsured != null && pol.NameInsured.IsPersonAccount) {
			titularId = pol.NameInsured.PersonContactId;
		}
		if (titularId == null) { return 0; }
		Contact titular = [SELECT Id, Name, Sexo__c FROM Contact WHERE Id = :titularId LIMIT 1];
		String claveTitular = normKey(titular.Name).normalizeSpace();
		String claveTitularPart = normKey(titularNombre == null ? '' : titularNombre).normalizeSpace();

		// Beneficiarios distintos del titular (un mismo nombre puede tener varios beneficios).
		Map<String, List<InsurancePolicyParticipant>> bens = new Map<String, List<InsurancePolicyParticipant>>();
		for (InsurancePolicyParticipant p : parts) {
			if (String.isBlank(p.ParticipantCode) || !p.ParticipantCode.startsWith('BEN')) { continue; }
			String k = normKey(p.ParticipantName == null ? '' : p.ParticipantName).normalizeSpace();
			if (String.isBlank(k) || k == claveTitular || k == claveTitularPart || p.PrimaryParticipantContactId == titularId) { continue; }
			if (!bens.containsKey(k)) { bens.put(k, new List<InsurancePolicyParticipant>()); }
			bens.get(k).add(p);
		}
		if (bens.isEmpty()) { return 0; }

		SObject grupo = grupoFamiliar(titular);
		Id grupoCuentaId = (Id) grupo.get('AccountId');

		// Miembros actuales del grupo (por contacto y por nombre).
		Map<Id, AccountContactRelation> acrPorContacto = new Map<Id, AccountContactRelation>();
		Map<String, Id> contactoPorNombre = new Map<String, Id>();
		for (AccountContactRelation a : [
			SELECT Id, ContactId, Contact.Name, Roles FROM AccountContactRelation WHERE AccountId = :grupoCuentaId
		]) {
			acrPorContacto.put(a.ContactId, a);
			contactoPorNombre.put(normKey(a.Contact.Name).normalizeSpace(), a.ContactId);
		}

		// El titular es miembro con función Titular.
		if (!acrPorContacto.containsKey(titular.Id)) {
			AccountContactRelation a = new AccountContactRelation(AccountId = grupoCuentaId, ContactId = titular.Id,
				Roles = 'Titular', IsActive = true);
			insert a;
			acrPorContacto.put(titular.Id, a);
		}

		// Contactos de los beneficiarios: el ya ligado al participante, uno del grupo con el mismo
		// nombre o uno nuevo bajo la cuenta del grupo.
		Map<String, Id> contactoDe = new Map<String, Id>();
		Map<String, Contact> nuevos = new Map<String, Contact>();
		for (String k : bens.keySet()) {
			Id cid = null;
			for (InsurancePolicyParticipant p : bens.get(k)) { if (p.PrimaryParticipantContactId != null) { cid = p.PrimaryParticipantContactId; } }
			if (cid == null) { cid = contactoPorNombre.get(k); }
			if (cid != null) { contactoDe.put(k, cid); continue; }
			Contact c = contactoDesdeNombre(bens.get(k)[0].ParticipantName, grupoCuentaId);
			String sexo = sexoDeRol(bens.get(k)[0].RelationshipToInsured);
			if (sexo != null) { c.Sexo__c = sexo; }
			nuevos.put(k, c);
		}
		if (!nuevos.isEmpty()) {
			insert nuevos.values();
			for (String k : nuevos.keySet()) { contactoDe.put(k, nuevos.get(k).Id); }
		}

		// Membresía con su función en el grupo (la relación directa se crea con el contacto).
		Map<Id, AccountContactRelation> acrs = new Map<Id, AccountContactRelation>();
		for (AccountContactRelation a : [
			SELECT Id, ContactId, Roles FROM AccountContactRelation
			WHERE AccountId = :grupoCuentaId AND ContactId IN :contactoDe.values()
		]) { acrs.put(a.ContactId, a); }
		List<AccountContactRelation> acrNuevas = new List<AccountContactRelation>();
		List<AccountContactRelation> acrCambios = new List<AccountContactRelation>();
		Boolean extendida = false;
		for (String k : contactoDe.keySet()) {
			String parentesco = bens.get(k)[0].RelationshipToInsured;
			String funcion = funcionEnGrupo(parentesco);
			if (funcion == 'Otro familiar') { extendida = true; }
			AccountContactRelation a = acrs.get(contactoDe.get(k));
			if (a == null) {
				acrNuevas.add(new AccountContactRelation(AccountId = grupoCuentaId, ContactId = contactoDe.get(k),
					Roles = funcion, IsActive = true));
			} else if (String.isBlank(a.Roles)) {
				a.Roles = funcion;
				acrCambios.add(a);
			}
		}
		if (!acrNuevas.isEmpty()) { insert acrNuevas; }
		if (!acrCambios.isEmpty()) { update acrCambios; }

		// Participantes de la póliza ligados a su contacto.
		List<InsurancePolicyParticipant> partCambios = new List<InsurancePolicyParticipant>();
		for (String k : contactoDe.keySet()) {
			for (InsurancePolicyParticipant p : bens.get(k)) {
				if (p.PrimaryParticipantContactId == null) {
					p.PrimaryParticipantContactId = contactoDe.get(k);
					partCambios.add(p);
				}
			}
		}
		if (!partCambios.isEmpty()) { update partCambios; }

		// Relaciones de parentesco titular ↔ beneficiario.
		crearParentescos(titular, contactoDe, bens);

		// Tamaño y subtipo del grupo.
		grupo.put('GroupSize', [SELECT COUNT() FROM AccountContactRelation WHERE AccountId = :grupoCuentaId AND IsActive = true]);
		if (extendida && grupo.get('Subtype') == 'Núcleo familiar') { grupo.put('Subtype', 'Familia extendida'); }
		update grupo;
		return contactoDe.size();
	}

	/**
	 * @creation date: 01/10/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Obtiene el grupo familiar del titular: el que ya tenga por su membresía o uno nuevo ("Familia
	 * <titular>") con su cuenta de negocio.
	 * @param titular: Contacto del titular
	 * @return Grupo familiar (registro de PartyRelationshipGroup)
	 */
	private static SObject grupoFamiliar(Contact titular) {
		Set<Id> cuentas = new Set<Id>();
		for (AccountContactRelation a : [SELECT AccountId FROM AccountContactRelation WHERE ContactId = :titular.Id]) {
			cuentas.add(a.AccountId);
		}
		for (SObject g : Database.query(
			'SELECT Id, AccountId, Subtype, GroupSize FROM PartyRelationshipGroup '
			+ 'WHERE AccountId IN :cuentas AND Category = \'Familia\' ORDER BY CreatedDate LIMIT 1'
		)) { return g; }

		String nombre = ('Familia ' + titular.Name.normalizeSpace()).left(80);
		Account cuenta = new Account(Name = nombre);
		// Cuenta del hogar: tipo general (no empresa), así no le aplican las reglas de cuentas empresariales.
		Map<String, Schema.RecordTypeInfo> rts = Schema.SObjectType.Account.getRecordTypeInfosByDeveloperName();
		Schema.RecordTypeInfo rt = rts.containsKey('Default_Account') ? rts.get('Default_Account') : rts.get('Business_Account');
		if (rt != null) { cuenta.RecordTypeId = rt.getRecordTypeId(); }
		insert cuenta;
		SObject g = nuevoRegistro('PartyRelationshipGroup');
		g.put('Name', nombre);
		g.put('AccountId', cuenta.Id);
		g.put('Type', 'Household');
		g.put('Category', 'Familia');
		g.put('Subtype', 'Núcleo familiar');
		g.put('Status', 'Active');
		g.put('StartDate', Date.today());
		insert g;
		return g;
	}

	/**
	 * @creation date: 01/10/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Arma un contacto nuevo con el nombre impreso: los dos últimos tokens son los apellidos.
	 * @param nombre: Nombre completo impreso
	 * @param accountId: Cuenta a la que pertenece el contacto
	 * @return Contacto sin insertar
	 */
	private static Contact contactoDesdeNombre(String nombre, Id accountId) {
		Contact c = new Contact(AccountId = accountId);
		List<String> t = nombre.normalizeSpace().split(' ');
		if (t.size() >= 3) {
			c.LastName = (t[t.size() - 2] + ' ' + t[t.size() - 1]).left(80);
			List<String> fn = new List<String>();
			for (Integer i = 0; i < t.size() - 2; i++) { fn.add(t[i]); }
			c.FirstName = String.join(fn, ' ').left(40);
		} else if (t.size() == 2) {
			c.FirstName = t[0].left(40); c.LastName = t[1].left(80);
		} else {
			c.LastName = nombre.normalizeSpace().left(80);
		}
		return c;
	}

	/**
	 * @creation date: 01/10/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Obtiene la función del miembro en el grupo según su parentesco con el titular (Cónyuge, Hijo(a),
	 * Padre / Madre u Otro familiar).
	 * @param parentesco: Parentesco con el titular
	 * @return Función para AccountContactRelation.Roles
	 */
	@TestVisible
	private static String funcionEnGrupo(String parentesco) {
		String p = normKey(parentesco == null ? '' : parentesco).normalizeSpace();
		if (p == 'marido' || p == 'mujer' || p.contains('conyug') || p.contains('espos')) { return 'Cónyuge'; }
		if (p == 'hijo' || p == 'hija') { return 'Hijo(a)'; }
		if (p == 'padre' || p == 'madre') { return 'Padre / Madre'; }
		return 'Otro familiar';
	}

	private static final Set<String> ROLES_FEMENINOS = new Set<String>{
		'hermana', 'hija', 'madre', 'mujer', 'abuela', 'nieta', 'tia', 'sobrina', 'suegra', 'nuera',
		'cunada', 'prima', 'esposa', 'media hermana', 'hermanastra', 'hijastra', 'madrastra', 'ex mujer'
	};

	/**
	 * @creation date: 01/10/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Obtiene el sexo que implica el parentesco impreso (Hermano → Masculino, Madre → Femenino).
	 * @param rol: Parentesco
	 * @return Femenino, Masculino o null
	 */
	@TestVisible
	private static String sexoDeRol(String rol) {
		if (String.isBlank(rol)) { return null; }
		String r = normKey(rol).normalizeSpace();
		if (r.contains('comun')) { return null; }
		return ROLES_FEMENINOS.contains(r) ? 'Femenino' : 'Masculino';
	}

	/**
	 * @creation date: 01/10/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Crea las relaciones de parentesco (ContactContactRelation) titular ↔ beneficiario en ambos
	 * sentidos con la definición recíproca correcta. Si ya existen y cambió la definición (p. ej. se capturó el sexo
	 * del titular), las corrige.
	 * @param titular: Contacto del titular (con Sexo__c)
	 * @param contactoDe: Contacto de cada beneficiario por su llave
	 * @param bens: Participantes beneficiarios por llave
	 * @return void
	 */
	private static void crearParentescos(Contact titular, Map<String, Id> contactoDe,
			Map<String, List<InsurancePolicyParticipant>> bens) {
		Map<String, List<SObject>> porRol = new Map<String, List<SObject>>();
		for (SObject r : Database.query(
			'SELECT Id, RoleName, RelatedRoleName, RelatedInverseRecordId FROM PartyRoleRelation '
			+ 'WHERE RelationshipObjectName = \'Contact_Contact_Relationship\''
		)) {
			String k = normKey((String) r.get('RoleName')).normalizeSpace();
			if (!porRol.containsKey(k)) { porRol.put(k, new List<SObject>()); }
			porRol.get(k).add(r);
		}
		Id titularId = titular.Id;
		Map<String, SObject> existentes = new Map<String, SObject>();
		for (SObject c : Database.query(
			'SELECT Id, ContactId, RelatedContactId, PartyRoleRelationId FROM ContactContactRelation '
			+ 'WHERE ContactId = :titularId OR RelatedContactId = :titularId'
		)) {
			existentes.put(c.get('ContactId') + '|' + c.get('RelatedContactId'), c);
		}

		List<SObject> directas = new List<SObject>();
		List<SObject> inversas = new List<SObject>();
		List<SObject> corregidas = new List<SObject>();
		for (String k : contactoDe.keySet()) {
			Id ben = contactoDe.get(k);
			SObject def = definicionParentesco(porRol, bens.get(k)[0].RelationshipToInsured, titular.Sexo__c);
			Id defInversa = def == null ? null
				: (def.get('RelatedInverseRecordId') != null ? (Id) def.get('RelatedInverseRecordId') : def.Id);
			SObject exDir = existentes.get(ben + '|' + titularId);
			SObject exInv = existentes.get(titularId + '|' + ben);
			if (exDir != null || exInv != null) {
				// Ya existe: solo se corrige la definición si cambió (p.ej. se capturó el sexo del titular).
				if (def != null && exDir != null && exDir.get('PartyRoleRelationId') != def.Id) {
					exDir.put('PartyRoleRelationId', def.Id);
					corregidas.add(exDir);
					if (exInv != null) {
						exInv.put('PartyRoleRelationId', defInversa);
						corregidas.add(exInv);
					}
				}
				continue;
			}
			if (def == null) { continue; }
			// RoleName = función del contacto (beneficiario); RelatedRoleName = la del relacionado (titular).
			directas.add(parentesco(ben, titularId, def.Id));
			inversas.add(parentesco(titularId, ben, defInversa));
		}
		if (!corregidas.isEmpty()) { update corregidas; }
		if (directas.isEmpty()) { return; }
		insert directas;
		insert inversas;
		for (Integer i = 0; i < directas.size(); i++) {
			directas[i].put('RelatedInverseRecordId', inversas[i].Id);
			inversas[i].put('RelatedInverseRecordId', directas[i].Id);
		}
		try {
			List<SObject> todas = new List<SObject>(directas);
			todas.addAll(inversas);
			update todas;
		} catch (Exception ignore) {}
	}

	/**
	 * @creation date: 12/10/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Arma una relación de parentesco (ContactContactRelation) activa desde hoy.
	 * @param contactoId: Contacto de la relación
	 * @param relacionadoId: Contacto relacionado
	 * @param definicionId: Definición recíproca (PartyRoleRelation)
	 * @return Registro sin insertar
	 */
	private static SObject parentesco(Id contactoId, Id relacionadoId, Id definicionId) {
		SObject r = nuevoRegistro('ContactContactRelation');
		r.put('ContactId', contactoId);
		r.put('RelatedContactId', relacionadoId);
		r.put('PartyRoleRelationId', definicionId);
		r.put('IsActive', true);
		r.put('StartDate', Date.today());
		return r;
	}

	/**
	 * @creation date: 12/10/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Indica si el org tiene habilitada la afiliación a grupos (grupo, definiciones recíprocas y
	 * relaciones entre contactos). En orgs sin la función esos objetos no existen.
	 * @return true si existen PartyRelationshipGroup, PartyRoleRelation y ContactContactRelation
	 */
	@TestVisible
	private static Boolean hayAfiliacionAGrupos() {
		Map<String, Schema.SObjectType> g = Schema.getGlobalDescribe();
		return g.containsKey('partyrelationshipgroup') && g.containsKey('partyrolerelation')
			&& g.containsKey('contactcontactrelation');
	}

	/**
	 * @creation date: 12/10/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Crea un registro vacío del objeto indicado por su nombre (para objetos que pueden no existir en
	 * el org y por eso no se referencian directamente).
	 * @param objeto: API name del objeto
	 * @return Registro nuevo sin insertar
	 */
	private static SObject nuevoRegistro(String objeto) {
		return Schema.getGlobalDescribe().get(objeto).newSObject();
	}

	/**
	 * @creation date: 01/10/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Elige la definición recíproca (registro de PartyRoleRelation) para un parentesco: el rol del beneficiario es
	 * el parentesco y el del titular se elige por su sexo. Sin sexo usa la simétrica o la masculina.
	 * @param porRol: Definiciones agrupadas por rol normalizado
	 * @param parentesco: Parentesco del beneficiario
	 * @param sexoTitular: Sexo del titular
	 * @return Definición elegida; null si no existe
	 */
	@TestVisible
	private static SObject definicionParentesco(Map<String, List<SObject>> porRol,
			String parentesco, String sexoTitular) {
		if (String.isBlank(parentesco)) { return null; }
		List<SObject> opciones = porRol.get(normKey(parentesco).normalizeSpace());
		if (opciones == null || opciones.isEmpty()) { return null; }
		String sexo = normKey(sexoTitular == null ? '' : sexoTitular);
		SObject simetrica = null, masculina = null;
		for (SObject r : opciones) {
			String relacionado = (String) r.get('RelatedRoleName');
			Boolean fem = ROLES_FEMENINOS.contains(normKey(relacionado).normalizeSpace());
			if (sexo.startsWith('fem') && fem) { return r; }
			if (sexo.startsWith('masc') && !fem) { return r; }
			if (relacionado == r.get('RoleName') && simetrica == null) { simetrica = r; }
			if (!fem && masculina == null) { masculina = r; }
		}
		if (simetrica != null) { return simetrica; }
		return masculina != null ? masculina : opciones[0];
	}

	/**
	 * @creation date: 18/09/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Crea el participante asegurado (persona) del PDF como contacto bajo la cuenta principal y como
	 * InsurancePolicyParticipant. No lo duplica si ya existe.
	 * @param policyId: Id de la InsurancePolicy
	 * @param accountId: Id de la cuenta principal
	 * @param d: Datos del PDF
	 * @return Número de participantes creados (0 o 1)
	 */
	private static Integer crearParticipanteDesdePdf(Id policyId, Id accountId, Map<String, Object> d) {
		if (accountId == null) { return 0; }
		Map<String, Object> per = (d.get('contratante') instanceof Map<String, Object>)
			? (Map<String, Object>) d.get('contratante') : null;
		Map<String, Object> aseg = (d.get('asegurado') instanceof Map<String, Object>)
			? (Map<String, Object>) d.get('asegurado') : null;
		String empresa = strOf(d.get('aseguradoNombre'));

		// GENÉRICO: la persona asegurada puede venir en distintos campos según la póliza.
		// Se toma el PRIMER candidato que sea una PERSONA real (distinta de la razón
		// social de la cuenta): conductor habitual → contratante → asegurado.
		// Si ninguno es persona (póliza a nombre de la propia cuenta), no se crea contacto
		// y se deja el participante de la cuenta.
		List<String> candidatos = new List<String>{
			strOf(d.get('conductorHabitual')),
			(per != null) ? strOf(per.get('nombre')) : null,
			(aseg != null) ? strOf(aseg.get('nombre')) : null
		};
		String nombre = null;
		for (String cand : candidatos) {
			if (String.isNotBlank(cand) && (String.isBlank(empresa) || !cand.equalsIgnoreCase(empresa))) {
				nombre = cand; break;
			}
		}
		if (String.isBlank(nombre)) { return 0; }

		// RFC/correo/teléfono: solo si pertenecen a ESTA persona (el contratante ES la persona).
		Boolean datosDeLaPersona = (per != null && nombre.equalsIgnoreCase(strOf(per.get('nombre'))));
		String rfc = datosDeLaPersona ? strOf(per.get('rfc')) : null;
		// Algunos PDF separan el correo con espacios ("nombre @ gmail . com").
		String email = datosDeLaPersona && per.get('email') != null ? strOf(per.get('email')).deleteWhitespace() : null;
		String tel = datosDeLaPersona ? strOf(per.get('telefono')) : null;

		// Busca el contacto bajo la cuenta comparando el nombre de forma TOLERANTE
		// (ignora acentos, mayúsculas y espacios). El Name compuesto del contacto casi
		// nunca coincide letra por letra con el texto del PDF; sin esto se creaba un
		// contacto nuevo (y un participante nuevo) en cada guardado.
		Id contactId = null;
		String claveBusca = normKey(nombre).replaceAll('\\s+', ' ');
		for (Contact c : [
			SELECT Id, Name FROM Contact WHERE AccountId = :accountId LIMIT 200
		]) {
			if (normKey(c.Name).replaceAll('\\s+', ' ') == claveBusca) { contactId = c.Id; break; }
		}
		if (contactId == null) {
			Contact c = new Contact(AccountId = accountId);
			List<String> t = nombre.trim().split('\\s+');
			if (t.size() >= 3) {
				c.LastName = (t[t.size() - 2] + ' ' + t[t.size() - 1]).left(80);
				List<String> fn = new List<String>();
				for (Integer i = 0; i < t.size() - 2; i++) { fn.add(t[i]); }
				c.FirstName = String.join(fn, ' ').left(40);
			} else if (t.size() == 2) {
				c.FirstName = t[0].left(40); c.LastName = t[1].left(80);
			} else {
				c.LastName = nombre.left(80);
			}
			// Correo y teléfono solo si tienen formato válido (evita reglas de validación).
			if (String.isNotBlank(email) && email.contains('@') && email.contains('.')) { c.Email = email; }
			if (String.isNotBlank(tel)) {
				String dig = tel.replaceAll('[^0-9]', '');
				if (dig.length() == 10 || (dig.length() == 12 && dig.startsWith('52'))) { c.Phone = tel; }
			}
			if (String.isNotBlank(rfc))   { try { c.put('RFC__c', rfc.toUpperCase()); } catch (Exception ignore) {} }
			insert c;
			contactId = c.Id;
		}

		// Fecha de nacimiento e identificación: de "asegurado" si es esta persona; si no, el RFC del contratante.
		Map<String, Object> persona = (aseg != null && nombre.equalsIgnoreCase(strOf(aseg.get('nombre')))) ? aseg : null;

		// Evita duplicar el participante: por contacto o por el mismo nombre. Si ya existe, solo se
		// completan sus datos.
		if (polizaTieneParticipante(policyId, contactId, nombre)) {
			String nom = normKey(nombre).replaceAll('\\s+', ' ');
			for (InsurancePolicyParticipant ex : [
				SELECT Id, PrimaryParticipantContactId, ParticipantName, FechaNacimiento__c, Identificacion__c
				FROM InsurancePolicyParticipant WHERE InsurancePolicyId = :policyId
			]) {
				Boolean mismo = (contactId != null && ex.PrimaryParticipantContactId == contactId)
					|| normKey(ex.ParticipantName == null ? '' : ex.ParticipantName).replaceAll('\\s+', ' ') == nom;
				if (mismo && aplicarDatosPersona(ex, persona, rfc)) { update ex; }
				if (mismo) { break; }
			}
			return 0;
		}

		InsurancePolicyParticipant part = new InsurancePolicyParticipant();
		part.InsurancePolicyId = policyId;
		part.PrimaryParticipantContactId = contactId;
		part.ParticipantName = nombre.left(255);
		String rol = pickPicklist(InsurancePolicyParticipant.Role.getDescribe(),
			new List<String>{ 'Insured', 'Covered Party', 'Named Insured', 'Asegurado', 'Insured Party', 'Covered' });
		if (String.isNotBlank(rol)) { part.Role = rol; }
		try { part.EffectiveDate = Date.today(); } catch (Exception ignore) {}
		// Completa Cuenta, Producto y detalle de prima desde la póliza.
		aplicarDatosParticipante(part, policyId, accountId);
		aplicarDatosPersona(part, persona, rfc);
		insert part;
		return 1;
	}

	/**
	 * @creation date: 27/10/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Crea como participantes (rol Asegurado) a las demás personas aseguradas del PDF
	 * ("aseguradosAdicionales": otro titular, cónyuge, dependientes), con su parentesco. No repite al titular ni a
	 * quien ya es participante. Es idempotente.
	 * @param policyId: Id de la InsurancePolicy
	 * @param accountId: Id de la cuenta principal
	 * @param d: Datos del PDF
	 * @return Número de participantes creados
	 */
	@TestVisible
	private static Integer crearAseguradosAdicionalesDesdePdf(Id policyId, Id accountId, Map<String, Object> d) {
		Object lista = d.get('aseguradosAdicionales');
		Map<String, Object> aseg = (d.get('asegurado') instanceof Map<String, Object>)
			? (Map<String, Object>) d.get('asegurado') : null;
		Boolean hayLista = (lista instanceof List<Object>) && !((List<Object>) lista).isEmpty();
		if (!hayLista && aseg == null) { return 0; }
		InsurancePolicy pol = [
			SELECT Id, ProductId, NameInsuredId, SourceOpportunityId
			FROM InsurancePolicy WHERE Id = :policyId LIMIT 1
		];
		Id acc = accountId != null ? accountId : resolverCuentaDePoliza(pol);
		String titular = normKey(nombreTitular(d)).normalizeSpace();
		String rol = pickPicklist(InsurancePolicyParticipant.Role.getDescribe(),
			new List<String>{ 'Insured', 'Covered Party', 'Named Insured', 'Asegurado', 'Insured Party', 'Covered' });
		Schema.DescribeFieldResult relDesc = InsurancePolicyParticipant.RelationshipToInsured.getDescribe();

		Set<String> ya = new Set<String>{ titular };
		Map<String, InsurancePolicyParticipant> existentes = new Map<String, InsurancePolicyParticipant>();
		for (InsurancePolicyParticipant p : [
			SELECT Id, ParticipantName, FechaNacimiento__c, Identificacion__c
			FROM InsurancePolicyParticipant WHERE InsurancePolicyId = :policyId
		]) {
			String k = normKey(p.ParticipantName).normalizeSpace();
			ya.add(k);
			if (!existentes.containsKey(k)) { existentes.put(k, p); }
		}
		List<InsurancePolicyParticipant> nuevos = new List<InsurancePolicyParticipant>();
		Map<Id, InsurancePolicyParticipant> actualizados = new Map<Id, InsurancePolicyParticipant>();
		// El titular ya es participante: se completan su fecha de nacimiento e identificación.
		InsurancePolicyParticipant exTitular = existentes.get(titular);
		if (exTitular != null && aplicarDatosPersona(exTitular, aseg, null)) { actualizados.put(exTitular.Id, exTitular); }
		for (Object o : hayLista ? (List<Object>) lista : new List<Object>()) {
			if (!(o instanceof Map<String, Object>)) { continue; }
			Map<String, Object> a = (Map<String, Object>) o;
			String nombre = strOf(a.get('nombre'));
			if (String.isBlank(nombre) || esElMismo(nombre)) { continue; }
			nombre = nombre.normalizeSpace();
			// Ya es participante: solo se completan su fecha de nacimiento e identificación.
			InsurancePolicyParticipant ex = existentes.get(normKey(nombre));
			if (ex != null && aplicarDatosPersona(ex, a, null)) { actualizados.put(ex.Id, ex); }
			if (!ya.add(normKey(nombre))) { continue; }
			InsurancePolicyParticipant p = new InsurancePolicyParticipant();
			p.InsurancePolicyId = policyId;
			p.ParticipantName = nombre.left(255);
			if (String.isNotBlank(rol)) { p.Role = rol; }
			String rel = parentescoPicklist(relDesc, strOf(a.get('parentesco')));
			if (String.isNotBlank(rel)) { p.RelationshipToInsured = rel; }
			if (acc != null) { p.PrimaryParticipantAccountId = acc; }
			if (pol.ProductId != null) { p.ProductId = pol.ProductId; }
			try { p.IsActiveParticipant = true; } catch (Exception ignore) {}
			try { p.EffectiveDate = Date.today(); } catch (Exception ignore) {}
			aplicarDatosPersona(p, a, null);
			nuevos.add(p);
		}
		if (!nuevos.isEmpty()) { insert nuevos; }
		if (!actualizados.isEmpty()) { update actualizados.values(); }
		return nuevos.size();
	}

	/**
	 * @creation date: 29/09/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Indica si la póliza ya tiene un participante para ese contacto o con el mismo nombre (evita
	 * insertarlo dos veces).
	 * @param policyId: Id de la InsurancePolicy
	 * @param contactId: Id del contacto
	 * @param nombre: Nombre del participante
	 * @return true si ya existe
	 */
	private static Boolean polizaTieneParticipante(Id policyId, Id contactId, String nombre) {
		String nom = normKey(nombre == null ? '' : nombre).replaceAll('\\s+', ' ');
		for (InsurancePolicyParticipant p : [
			SELECT PrimaryParticipantContactId, ParticipantName
			FROM InsurancePolicyParticipant WHERE InsurancePolicyId = :policyId
		]) {
			if (contactId != null && p.PrimaryParticipantContactId == contactId) { return true; }
			if (String.isNotBlank(nom)
				&& normKey(p.ParticipantName == null ? '' : p.ParticipantName).replaceAll('\\s+', ' ') == nom) {
				return true;
			}
		}
		return false;
	}

	/**
	 * @creation date: 24/09/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Completa en el participante los datos de la póliza: cuenta del asegurado, producto y detalle de
	 * prima. Cada campo se asigna con tolerancia por si el org lo tiene de solo lectura.
	 * @param part: Participante a completar
	 * @param policyId: Id de la InsurancePolicy
	 * @param accountId: Id de la cuenta del asegurado
	 * @return void
	 */
	private static void aplicarDatosParticipante(InsurancePolicyParticipant part, Id policyId, Id accountId) {
		InsurancePolicy pol = null;
		for (InsurancePolicy p : [
			SELECT ProductId, PremiumAmount, NameInsuredId, SourceOpportunityId
			FROM InsurancePolicy WHERE Id = :policyId LIMIT 1
		]) { pol = p; }
		if (pol == null) { return; }
		// Participante activo.
		try { part.IsActiveParticipant = true; } catch (Exception ignore) {}
		// Cuenta del asegurado: la recibida o, si no llega, la de la póliza.
		Id acc = accountId != null ? accountId : resolverCuentaDePoliza(pol);
		if (acc != null && part.PrimaryParticipantAccountId == null) {
			try { part.PrimaryParticipantAccountId = acc; } catch (Exception ignore) {}
		}
		// Producto de la póliza.
		if (pol.ProductId != null) { try { part.ProductId = pol.ProductId; } catch (Exception ignore) {} }
		// Detalle de prima: se copia la prima de la póliza (evita que quede en 0).
		if (pol.PremiumAmount != null) {
			for (String campo : new List<String>{
				'StandardPremiumAmount', 'TermPremiumAmount', 'TotalStandardAmount', 'TotalTermAmount'
			}) {
				try { part.put(campo, pol.PremiumAmount); } catch (Exception ignore) {}
			}
		}
	}

	/**
	 * @creation date: 20/09/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Completa los campos vacíos de la cuenta (RFC, dirección, teléfono) con los datos del PDF. No
	 * sobrescribe lo ya capturado.
	 * @param accountId: Id de la cuenta
	 * @param d: Datos del PDF
	 * @return void
	 */
	private static void completarCuentaDesdePdf(Id accountId, Map<String, Object> d) {
		if (accountId == null) { return; }
		Object cObj = d.get('contratante');
		if (!(cObj instanceof Map<String, Object>)) { return; }
		Map<String, Object> c = (Map<String, Object>) cObj;
		String rfc = strOf(c.get('rfc'));
		if (String.isBlank(rfc)) { rfc = strOf(d.get('rfc')); }
		String tel = strOf(c.get('telefono'));
		Map<String, Object> dir = (c.get('direccion') instanceof Map<String, Object>)
			? (Map<String, Object>) c.get('direccion') : new Map<String, Object>();
		String calle = strOf(dir.get('calle'));
		String colonia = strOf(dir.get('colonia'));
		String cp = strOf(dir.get('cp'));
		String municipio = strOf(dir.get('municipio'));
		String estado = strOf(dir.get('estado'));
		String calleFull = String.isNotBlank(colonia)
			? ((String.isNotBlank(calle) ? calle + ', ' : '') + colonia) : calle;

		Account acc = [
			SELECT Id, IsPersonAccount, Phone,
				   BillingStreet, BillingCity, BillingState, BillingPostalCode,
				   PersonMailingStreet, PersonMailingCity, PersonMailingState, PersonMailingPostalCode,
				   PersonEmail, RFC__pc
			FROM Account WHERE Id = :accountId LIMIT 1
		];
		Account upd = new Account(Id = accountId);
		Boolean cambio = false;

		// Teléfono: solo si está vacío y tiene formato válido.
		if (String.isBlank(acc.Phone) && String.isNotBlank(tel)) {
			String dig = tel.replaceAll('[^0-9]', '');
			if (dig.length() == 10 || (dig.length() == 12 && dig.startsWith('52'))) { upd.Phone = tel; cambio = true; }
		}

		if (acc.IsPersonAccount) {
			if (String.isBlank(acc.PersonMailingStreet) && String.isNotBlank(calleFull)) { upd.PersonMailingStreet = calleFull.left(255); cambio = true; }
			if (String.isBlank(acc.PersonMailingPostalCode) && String.isNotBlank(cp)) { upd.PersonMailingPostalCode = cp; cambio = true; }
			if (String.isBlank(acc.PersonMailingCity) && String.isNotBlank(municipio)) { upd.PersonMailingCity = municipio; cambio = true; }
			if (String.isBlank(acc.PersonMailingState) && String.isNotBlank(estado)) { upd.PersonMailingState = estado; cambio = true; }
			if (String.isNotBlank(rfc) && String.isBlank((String) acc.get('RFC__pc'))) {
				try { upd.put('RFC__pc', rfc.toUpperCase()); cambio = true; } catch (Exception ignore) {}
			}
		} else {
			if (String.isBlank(acc.BillingStreet) && String.isNotBlank(calleFull)) { upd.BillingStreet = calleFull.left(255); cambio = true; }
			if (String.isBlank(acc.BillingPostalCode) && String.isNotBlank(cp)) { upd.BillingPostalCode = cp; cambio = true; }
			if (String.isBlank(acc.BillingCity) && String.isNotBlank(municipio)) { upd.BillingCity = municipio; cambio = true; }
			if (String.isBlank(acc.BillingState) && String.isNotBlank(estado)) { upd.BillingState = estado; cambio = true; }
			if (String.isNotBlank(rfc) && Schema.SObjectType.Account.fields.getMap().containsKey('rfc__c')) {
				try {
					List<Account> cur = Database.query('SELECT RFC__c FROM Account WHERE Id = :accountId LIMIT 1');
					if (!cur.isEmpty() && String.isBlank((String) cur[0].get('RFC__c'))) { upd.put('RFC__c', rfc.toUpperCase()); cambio = true; }
				} catch (Exception ignore) {}
			}
		}

		if (cambio) { try { update upd; } catch (Exception ignore) {} }
	}

	/**
	 * @creation date: 18/09/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Crea o actualiza el CustomerProperty del asegurado con los datos del PDF: el vehículo si el
	 * PDF trae datos de auto; si no, el bien asegurado de la póliza (cualquier ramo).
	 * @param policyId: Id de la InsurancePolicy
	 * @param accountId: Id de la cuenta del asegurado
	 * @param d: Datos del PDF
	 * @return Id del CustomerProperty; null si no hay cuenta
	 */
	private static Id guardarBienDesdePdf(Id policyId, Id accountId, Map<String, Object> d) {
		if (accountId == null) { return null; }
		Object bienO = d.get('bienAsegurado');
		Map<String, Object> bien = (bienO instanceof Map<String, Object>)
			? (Map<String, Object>) bienO
			: new Map<String, Object>();
		Map<String, String> a = new Map<String, String>();
		if (bien.get('atributos') instanceof List<Object>) {
			for (Object o : (List<Object>) bien.get('atributos')) {
				if (o instanceof Map<String, Object>) {
					Map<String, Object> mm = (Map<String, Object>) o;
					a.put(normKey(strOf(mm.get('campo'))), strOf(mm.get('valor')));
				}
			}
		}
		// La IA nombra los atributos de distintas formas ("Serie", "No. de serie", "VIN"...): se busca por sinónimos.
		String descBienTxt = strOf(bien.get('descripcion'));
		String vin = attrVehiculo(a, new List<String>{ 'numero de serie', 'no de serie', 'serie', 'vin', 'niv' });
		if (vin != null) { vin = vin.deleteWhitespace().toUpperCase(); }
		// Sin serie en los atributos (la IA a veces la deja en la descripción): un VIN de 17 caracteres en cualquier valor.
		if (String.isBlank(vin)) {
			String todo = descBienTxt == null ? '' : descBienTxt;
			for (String v : a.values()) { if (v != null) { todo += ' ' + v; } }
			vin = buscarVin(todo);
		}
		String marca = attrVehiculo(a, new List<String>{ 'marca' });
		// En México "Modelo" suele ser el AÑO. Si "modelo" es un año de 4 dígitos, va a
		// MakeYear; el nombre real del modelo (ej. X3) viene en "submarca".
		String modeloRaw = attrVehiculo(a, new List<String>{ 'modelo' });
		Boolean modeloEsAnio = String.isNotBlank(modeloRaw) && Pattern.matches('\\s*(19|20)\\d{2}\\s*', modeloRaw);
		String modelo = modeloEsAnio ? attrVehiculo(a, new List<String>{ 'submarca', 'version', 'linea' }) : modeloRaw;
		Decimal anioD = parseMonto(attrVehiculo(a, new List<String>{ 'ano', 'ano modelo', 'anio' }));
		if (anioD == null && modeloEsAnio) { anioD = parseMonto(modeloRaw); }
		Integer anio = (anioD != null) ? anioD.intValue() : null;
		// Sin marca/modelo en los atributos se toman de la descripción del bien ("GMOTORS ACADIA E DENALI ... Modelo 2017"):
		// la primera palabra es la marca y el resto el modelo. Solo si el bien es un vehículo.
		Boolean esVehiculo = Pattern.matches('(?is).*(veh[ií]culo|auto|cami[oó]n|moto).*',
			strOf(bien.get('tipo')) + ' ' + strOf(d.get('ramo')));
		if (esVehiculo && String.isNotBlank(descBienTxt) && (String.isBlank(marca) || String.isBlank(modelo))) {
			// Sin los datos que la IA a veces agrega al final ("Serie ... Motor ... Modelo 2017 ...") ni el año suelto.
			String limpia = descBienTxt
				.replaceAll('(?i)[,.]?\\s+(?:no\\.?\\s*de\\s*)?(?:serie|vin|niv)\\s*[:#]?\\s*[A-Z0-9]{8,}.*$', '')
				.replaceAll('(?i)[,.]?\\s+(?:motor|placas?|ocupantes|servicio)\\s*:?\\s*[A-Z0-9]{2,}.*$', '')
				.replaceAll('(?i)[,.]?\\s*modelo\\s*:?\\s*(19|20)\\d{2}.*$', '')
				.replaceAll('[,.]?\\s*(19|20)\\d{2}\\s*$', '')
				.replaceAll('[,.\\s]+$', '')
				.normalizeSpace();
			Integer esp = limpia.indexOf(' ');
			if (String.isBlank(marca) && esp > 0) { marca = limpia.substring(0, esp); }
			if (String.isBlank(modelo)) { modelo = esp > 0 ? limpia.substring(esp + 1) : limpia; }
			if (anio == null) {
				Matcher mAnio = Pattern.compile('(?i)modelo\\s*((?:19|20)\\d{2})').matcher(descBienTxt);
				if (mAnio.find()) { anio = Integer.valueOf(mAnio.group(1)); }
			}
		}
		String motor = attrVehiculo(a, new List<String>{ 'numero de motor', 'no de motor', 'motor' });
		String placas = attrVehiculo(a, new List<String>{ 'placas', 'placa', 'matricula' });
		Decimal pasajeros = parseMonto(attrVehiculo(a, new List<String>{ 'ocupantes', 'pasajeros', 'capacidad', 'numero de pasajeros' }));
		String uso = attrVehiculo(a, new List<String>{ 'uso' });
		String servicio = attrVehiculo(a, new List<String>{ 'servicio' });
		String color = attrVehiculo(a, new List<String>{ 'color' });
		String tipoVeh = attrVehiculo(a, new List<String>{ 'tipo de unidad', 'tipo de vehiculo', 'tipo' });
		String carroceria = attrVehiculo(a, new List<String>{ 'carroceria' });
		String clave = attrVehiculo(a, new List<String>{ 'clave interna', 'clave vehicular', 'clave amis', 'clave', 'tarifa' });
		// Sin identificadores de vehículo no se crea un vehículo: ramos sin auto (GMM, Vida, Daños, Mascotas)
		// guardan su bien asegurado en un CustomerProperty propio de la póliza.
		if (String.isBlank(vin) && String.isBlank(marca) && String.isBlank(modelo) && anio == null) {
			InsurancePolicy pol = [SELECT Id, Name, Ramo__c FROM InsurancePolicy WHERE Id = :policyId LIMIT 1];
			return guardarBienGenerico(pol, accountId, bien);
		}
		// Mismo auto = no duplicar: busca por VIN y, si no, por Marca+Modelo+Año
		// (el identificador puede diferir entre la cotización y la póliza).
		CustomerProperty cp = null;
		if (String.isNotBlank(vin)) {
			for (CustomerProperty c : [
				SELECT Id FROM CustomerProperty
				WHERE PrimaryOwnerId = :accountId AND Vin = :vin LIMIT 1
			]) { cp = c; }
		}
		// Al volver a analizar el PDF se actualiza el vehículo que ya está ligado a la póliza (no se crea otro).
		if (cp == null) {
			for (InsurancePolicyAsset ipa : [
				SELECT CustomerPropertyId FROM InsurancePolicyAsset
				WHERE InsurancePolicyId = :policyId AND CustomerPropertyId != null ORDER BY CreatedDate ASC LIMIT 1
			]) {
				for (CustomerProperty c : [
					SELECT Id, Vin FROM CustomerProperty WHERE Id = :ipa.CustomerPropertyId AND PrimaryOwnerId = :accountId
				]) {
					// Si el ligado es otro auto (otro VIN), no se sobrescribe.
					if (String.isBlank(c.Vin) || String.isBlank(vin) || c.Vin == vin) { cp = c; }
				}
			}
		}
		if (cp == null && String.isNotBlank(marca) && String.isNotBlank(modelo) && anio != null) {
			for (CustomerProperty c : [
				SELECT Id FROM CustomerProperty
				WHERE PrimaryOwnerId = :accountId AND Make = :marca AND ModelName = :modelo AND MakeYear = :anio
				LIMIT 1
			]) { cp = c; }
		}
		if (cp == null) { cp = new CustomerProperty(PrimaryOwnerId = accountId); }
		if (String.isNotBlank(marca))      { cp.Make = marca.left(255); }
		if (String.isNotBlank(modelo))     { cp.ModelName = modelo.left(255); }
		if (String.isNotBlank(vin))        { cp.Vin = vin.left(255); }
		if (String.isNotBlank(motor))      { cp.Motor__c = motor.left(40); }
		if (String.isNotBlank(placas))     { cp.RegistrationNumber = placas.deleteWhitespace().toUpperCase().left(255); }
		if (pasajeros != null)             { try { cp.PassengerSeatCapacity = pasajeros.intValue(); } catch (Exception ignore) {} }
		if (String.isNotBlank(descBienTxt)) { cp.Description = descBienTxt.left(255); }
		if (anio != null) { try { cp.put('MakeYear', anio); } catch (Exception ignore) {} }
		if (String.isNotBlank(uso))        { cp.Uso__c = uso.left(40); }
		if (String.isNotBlank(servicio))   { cp.Servicio__c = servicio.left(40); }
		if (String.isNotBlank(color))      { cp.Color__c = color.left(30); }
		if (String.isNotBlank(tipoVeh))    { cp.TipoVehiculo__c = tipoVeh.left(40); }
		if (String.isNotBlank(carroceria)) { cp.Carroceria__c = carroceria.left(40); }
		if (String.isNotBlank(clave))      { cp.TarifaAseguradora__c = clave.left(10); }
		upsert cp;
		return cp.Id;
	}

	/**
	 * @creation date: 29/10/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Póliza de Daños con varias ubicaciones (un inciso por ubicación): un CustomerProperty por
	 * domicilio distinto del cliente (si ya existe uno con el mismo domicilio se reúsa) con todos los datos del PDF
	 * (domicilio desglosado, pisos, sótano, cajones, techo, giro, suma asegurada y en la descripción el resto) y un
	 * InsurancePolicyAsset que lo liga a la póliza con la prima del inciso. Es idempotente.
	 * @param policyId: Id de la InsurancePolicy
	 * @param accountId: Id de la cuenta del asegurado
	 * @param ubicaciones: lista leída del PDF: {direccion, inciso, giro, techos, muros, entrepisos, pisosAltos,
	 *        sotanos, constaDe, cajones, zonaTev, zonaFh, sustanciasExplosivas, sustanciasInflamables,
	 *        sumaAsegurada, primaNeta, primaTotal}
	 * @return Número de ubicaciones ligadas a la póliza
	 */
	public static Integer guardarUbicacionesDesdePdf(Id policyId, Id accountId, List<Object> ubicaciones) {
		if (accountId == null || ubicaciones == null || ubicaciones.isEmpty()) { return 0; }
		InsurancePolicy pol = [
			SELECT Id, Name, ProductId, EffectiveDate, ExpirationDate FROM InsurancePolicy WHERE Id = :policyId LIMIT 1
		];
		// Ubicaciones distintas por domicilio (el mismo domicilio en dos incisos es una sola).
		Map<String, Map<String, Object>> porDireccion = new Map<String, Map<String, Object>>();
		for (Object o : ubicaciones) {
			if (!(o instanceof Map<String, Object>)) { continue; }
			Map<String, Object> u = new Map<String, Object>((Map<String, Object>) o);
			String dir = strOf(u.get('direccion'));
			if (String.isBlank(dir)) { continue; }
			u.put('direccion', dir.normalizeSpace());
			Map<String, String> partes = partirDireccion(dir);
			u.put('partes', partes);
			String k = llaveUbicacion(partes.get('calle'), partes.get('colonia'), partes.get('cp'));
			Map<String, Object> ya = porDireccion.get(k);
			if (ya == null) {
				porDireccion.put(k, u);
			} else if (String.isNotBlank(strOf(u.get('inciso')))) {
				String inc = strOf(ya.get('inciso'));
				ya.put('inciso', String.isBlank(inc) ? strOf(u.get('inciso')) : inc + ', ' + strOf(u.get('inciso')));
			}
		}
		if (porDireccion.isEmpty()) { return 0; }

		// Bienes del cliente que ya tienen ese domicilio.
		Map<String, CustomerProperty> existentes = new Map<String, CustomerProperty>();
		for (CustomerProperty c : [
			SELECT Id, Street, PostalCode FROM CustomerProperty
			WHERE PrimaryOwnerId = :accountId AND Street != null
			ORDER BY CreatedDate ASC LIMIT 5000
		]) {
			String k = llaveUbicacion(c.Street, null, c.PostalCode);
			if (!existentes.containsKey(k)) { existentes.put(k, c); }
		}
		Map<String, CustomerProperty> porLlave = new Map<String, CustomerProperty>();
		for (String k : porDireccion.keySet()) {
			CustomerProperty cp = existentes.get(k);
			if (cp == null) { cp = new CustomerProperty(PrimaryOwnerId = accountId); }
			llenarUbicacion(cp, porDireccion.get(k), pol.Name);
			porLlave.put(k, cp);
		}
		upsert porLlave.values();

		// Bien de póliza por ubicación (si ya está ligada, no se repite; solo se le pone el número de inciso si no lo tiene).
		Map<Id, InsurancePolicyAsset> ligados = new Map<Id, InsurancePolicyAsset>();
		for (InsurancePolicyAsset a : [
			SELECT Id, CustomerPropertyId, AssetCode FROM InsurancePolicyAsset WHERE InsurancePolicyId = :policyId AND CustomerPropertyId != null
		]) { ligados.put(a.CustomerPropertyId, a); }
		List<InsurancePolicyAsset> nuevos = new List<InsurancePolicyAsset>();
		List<InsurancePolicyAsset> conInciso = new List<InsurancePolicyAsset>();
		for (String k : porLlave.keySet()) {
			CustomerProperty cp = porLlave.get(k);
			Map<String, Object> u = porDireccion.get(k);
			String inc = strOf(u.get('inciso'));
			InsurancePolicyAsset yaLigado = ligados.get(cp.Id);
			if (yaLigado != null) {
				if (String.isBlank(yaLigado.AssetCode) && codigoInciso(inc) != null) {
					conInciso.add(new InsurancePolicyAsset(Id = yaLigado.Id, AssetCode = codigoInciso(inc)));
				}
				continue;
			}
			String nombre = (String.isNotBlank(inc) ? 'Inciso ' + inc + ' - ' : '') + strOf(u.get('direccion'));
			InsurancePolicyAsset ipa = new InsurancePolicyAsset(
				InsurancePolicyId = policyId, AssetName = nombre.left(255), IsActive = true, CustomerPropertyId = cp.Id,
				AssetCode = codigoInciso(inc)
			);
			if (pol.ProductId != null) { ipa.ProductId = pol.ProductId; }
			if (pol.EffectiveDate != null) { ipa.EffectiveFromDate = pol.EffectiveDate.date(); }
			if (pol.ExpirationDate != null) { ipa.EffectiveToDate = pol.ExpirationDate.date(); }
			Decimal prima = parseMonto(strOf(u.get('primaTotal')));
			if (prima != null) { ipa.StandardPremiumAmount = prima; }
			Decimal suma = parseMonto(strOf(u.get('sumaAsegurada')));
			if (suma != null) { ipa.Suma_Asegurada__c = suma; }
			nuevos.add(ipa);
		}
		if (!nuevos.isEmpty()) { insert nuevos; }
		if (!conInciso.isEmpty()) { update conInciso; }
		return porLlave.size();
	}

	/**
	 * @creation date: 29/10/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Póliza de flotilla / colectiva de autos (un inciso por vehículo): por cada vehículo un
	 * CustomerProperty del cliente (se reúsa el que tenga el mismo número de serie) con los datos del vehículo y del
	 * asegurado, un InsurancePolicyAsset que lo liga a la póliza con la prima del inciso y un Inciso_Flotilla__c
	 * ligado a la póliza, a la oportunidad y al vehículo con sus coberturas y primas. Los incisos del censo de
	 * vehículos de la oportunidad con la misma serie se ligan a la póliza en vez de duplicarse. Es idempotente.
	 * @param policyId: Id de la InsurancePolicy
	 * @param accountId: Id de la cuenta del asegurado
	 * @param oppId: Id de la oportunidad origen (puede ser null)
	 * @param vehiculos: lista leída del PDF: {inciso, asegurado, rfc, domicilio, calle, ciudadEstado, cp, contratante,
	 *        conductor, marca, anio, descripcion, serie, placas, pasajeros, motor, uso, tipoVehiculo, clave, tipoCarga,
	 *        tipoValor, deducibleDM, deducibleRT, responsabilidadCivil, gastosMedicos, muerteConductor, primaNeta,
	 *        gastosExpedicion, iva, primaTotal}
	 * @return Número de vehículos ligados a la póliza
	 */
	@TestVisible
	public static Integer guardarVehiculosDesdePdf(Id policyId, Id accountId, Id oppId, List<Object> vehiculos) {
		if (accountId == null || vehiculos == null || vehiculos.isEmpty()) { return 0; }
		InsurancePolicy pol = [
			SELECT Id, Name, ProductId, EffectiveDate, ExpirationDate FROM InsurancePolicy WHERE Id = :policyId LIMIT 1
		];
		// Vehículos distintos por número de serie (sin serie, por inciso).
		Map<String, Map<String, Object>> porLlave = new Map<String, Map<String, Object>>();
		Set<String> series = new Set<String>();
		for (Object o : vehiculos) {
			if (!(o instanceof Map<String, Object>)) { continue; }
			Map<String, Object> v = (Map<String, Object>) o;
			String serie = valorVehiculo(v, 'serie');
			String inciso = valorVehiculo(v, 'inciso');
			if (String.isBlank(serie) && String.isBlank(inciso)) { continue; }
			String k = String.isNotBlank(serie) ? serie.toUpperCase() : 'inciso ' + inciso;
			if (!porLlave.containsKey(k)) { porLlave.put(k, v); }
			if (String.isNotBlank(serie)) { series.add(serie.toUpperCase()); }
		}
		if (porLlave.isEmpty()) { return 0; }

		// Incisos que ya tiene la póliza (al volver a cargar el PDF se actualizan) y bienes del cliente con esa serie.
		Map<String, Inciso_Flotilla__c> incisos = new Map<String, Inciso_Flotilla__c>();
		for (Inciso_Flotilla__c i : [
			SELECT Id, Numero_Inciso__c, Serie__c, Vehiculo__c, Descripcion__c FROM Inciso_Flotilla__c WHERE Poliza__c = :policyId
		]) {
			incisos.put(String.isNotBlank(i.Serie__c) ? i.Serie__c.toUpperCase() : 'inciso ' + i.Numero_Inciso__c, i);
		}
		// Vehículos del censo de la oportunidad (sin póliza ni cotización) con la misma serie: se ligan a esta póliza.
		if (oppId != null && !series.isEmpty()) {
			for (Inciso_Flotilla__c i : [
				SELECT Id, Numero_Inciso__c, Serie__c, Vehiculo__c, Descripcion__c FROM Inciso_Flotilla__c
				WHERE Oportunidad__c = :oppId AND Poliza__c = null AND Cotizacion__c = null AND Serie__c IN :series
				ORDER BY CreatedDate ASC
			]) {
				String k = i.Serie__c.toUpperCase();
				if (!incisos.containsKey(k)) { incisos.put(k, i); }
			}
		}
		// Inciso de la póliza con el mismo número pero otra serie (ej. una carga anterior leyó mal el VIN o tomó el
		// folio del recibo): se actualiza ese inciso en vez de crear otro con el mismo número. No se toma si su serie
		// es la de otro vehículo de esta carga.
		Set<Id> yaUsados = new Set<Id>();
		for (String k : porLlave.keySet()) {
			if (incisos.containsKey(k)) { yaUsados.add(incisos.get(k).Id); }
		}
		Map<String, Inciso_Flotilla__c> porNumero = new Map<String, Inciso_Flotilla__c>();
		for (Inciso_Flotilla__c i : incisos.values()) {
			String num = codigoInciso(i.Numero_Inciso__c);
			Boolean serieDeOtro = String.isNotBlank(i.Serie__c) && porLlave.containsKey(i.Serie__c.toUpperCase());
			if (num != null && i.Id != null && !serieDeOtro && !yaUsados.contains(i.Id) && !porNumero.containsKey(num)) {
				porNumero.put(num, i);
			}
		}
		for (String k : porLlave.keySet()) {
			if (incisos.containsKey(k)) { continue; }
			String num = codigoInciso(valorVehiculo(porLlave.get(k), 'inciso'));
			Inciso_Flotilla__c mismoNumero = num == null ? null : porNumero.remove(num);
			if (mismoNumero != null) { incisos.put(k, mismoNumero); }
		}
		Map<String, CustomerProperty> porSerie = new Map<String, CustomerProperty>();
		if (!series.isEmpty()) {
			for (CustomerProperty c : [
				SELECT Id, Vin FROM CustomerProperty WHERE PrimaryOwnerId = :accountId AND Vin IN :series
				ORDER BY CreatedDate ASC
			]) {
				if (!porSerie.containsKey(c.Vin.toUpperCase())) { porSerie.put(c.Vin.toUpperCase(), c); }
			}
		}
		Map<String, CustomerProperty> bienes = new Map<String, CustomerProperty>();
		for (String k : porLlave.keySet()) {
			CustomerProperty cp = porSerie.get(k);
			Inciso_Flotilla__c ya = incisos.get(k);
			if (cp == null && ya != null && ya.Vehiculo__c != null) { cp = new CustomerProperty(Id = ya.Vehiculo__c); }
			if (cp == null) { cp = new CustomerProperty(PrimaryOwnerId = accountId); }
			llenarVehiculo(cp, porLlave.get(k), pol.Name);
			bienes.put(k, cp);
		}
		upsert bienes.values();

		// Bien de póliza por vehículo (si ya está ligado, no se repite; solo se le pone el número de inciso si no lo tiene).
		Map<Id, InsurancePolicyAsset> ligados = new Map<Id, InsurancePolicyAsset>();
		for (InsurancePolicyAsset a : [
			SELECT Id, CustomerPropertyId, AssetCode FROM InsurancePolicyAsset WHERE InsurancePolicyId = :policyId AND CustomerPropertyId != null
		]) { ligados.put(a.CustomerPropertyId, a); }
		List<InsurancePolicyAsset> nuevos = new List<InsurancePolicyAsset>();
		List<InsurancePolicyAsset> conInciso = new List<InsurancePolicyAsset>();
		List<Inciso_Flotilla__c> flotilla = new List<Inciso_Flotilla__c>();
		for (String k : porLlave.keySet()) {
			Map<String, Object> v = porLlave.get(k);
			CustomerProperty cp = bienes.get(k);
			String inciso = valorVehiculo(v, 'inciso');
			String vehiculo = nombreVehiculo(v);
			InsurancePolicyAsset yaLigado = ligados.get(cp.Id);
			if (yaLigado != null && String.isBlank(yaLigado.AssetCode) && codigoInciso(inciso) != null) {
				conInciso.add(new InsurancePolicyAsset(Id = yaLigado.Id, AssetCode = codigoInciso(inciso)));
			}
			if (yaLigado == null) {
				InsurancePolicyAsset ipa = new InsurancePolicyAsset(
					InsurancePolicyId = policyId, IsActive = true, CustomerPropertyId = cp.Id, AssetCode = codigoInciso(inciso),
					AssetName = ((String.isNotBlank(inciso) ? 'Inciso ' + inciso + ' - ' : '') + vehiculo).left(255)
				);
				if (pol.ProductId != null) { ipa.ProductId = pol.ProductId; }
				if (pol.EffectiveDate != null) { ipa.EffectiveFromDate = pol.EffectiveDate.date(); }
				if (pol.ExpirationDate != null) { ipa.EffectiveToDate = pol.ExpirationDate.date(); }
				Decimal prima = parseMonto(valorVehiculo(v, 'primaTotal'));
				if (prima != null) { ipa.StandardPremiumAmount = prima; }
				nuevos.add(ipa);
			}

			Inciso_Flotilla__c inc = incisos.containsKey(k) ? incisos.get(k) : new Inciso_Flotilla__c();
			inc.Poliza__c = policyId;
			inc.Vehiculo__c = cp.Id;
			if (oppId != null) { inc.Oportunidad__c = oppId; }
			Decimal numero = parseMonto(inciso);
			if (numero != null) { inc.Numero_Inciso__c = numero; }
			// Solo se escribe lo que trae el archivo: al complementar con otro archivo (ej. un Excel con menos
			// columnas) no se borran los datos que el inciso ya tenía.
			String serie = valorVehiculo(v, 'serie');
			if (serie != null) { inc.Serie__c = serie.left(30); }
			String placas = valorVehiculo(v, 'placas');
			if (placas != null) { inc.Placas__c = placas.left(20); }
			Decimal anio = parseMonto(valorVehiculo(v, 'anio'));
			if (anio != null) { inc.Modelo__c = anio; }
			Boolean traeVehiculo = valorVehiculo(v, 'marca') != null || valorVehiculo(v, 'descripcion') != null;
			if (traeVehiculo || String.isBlank(inc.Descripcion__c)) { inc.Descripcion__c = vehiculo.left(255); }
			String tipo = valorVehiculo(v, 'tipoVehiculo');
			if (tipo != null) { inc.Tipo_Vehiculo__c = tipo.left(80); }
			String uso = valorVehiculo(v, 'uso');
			if (uso != null) { inc.Uso__c = uso.left(60); }
			String clave = valorVehiculo(v, 'clave');
			if (clave != null) { inc.Clave_Vehicular__c = clave.left(30); }
			String tipoValor = valorVehiculo(v, 'tipoValor');
			if (tipoValor != null) { inc.Tipo_Valor__c = tipoValor.left(40); }
			Decimal dedDM = parseMonto(valorVehiculo(v, 'deducibleDM'));
			if (dedDM != null) { inc.Deducible_DM__c = dedDM; }
			Decimal dedRT = parseMonto(valorVehiculo(v, 'deducibleRT'));
			if (dedRT != null) { inc.Deducible_RT__c = dedRT; }
			Decimal rc = parseMonto(valorVehiculo(v, 'responsabilidadCivil'));
			if (rc != null) { inc.Responsabilidad_Civil__c = rc; }
			Decimal gm = parseMonto(valorVehiculo(v, 'gastosMedicos'));
			if (gm != null) { inc.Gastos_Medicos__c = gm; }
			Decimal muerte = parseMonto(valorVehiculo(v, 'muerteConductor'));
			if (muerte != null) { inc.Muerte_Conductor__c = muerte; }
			Decimal primaNeta = parseMonto(valorVehiculo(v, 'primaNeta'));
			if (primaNeta != null) { inc.Prima_Neta__c = primaNeta; }
			Decimal primaTotal = parseMonto(valorVehiculo(v, 'primaTotal'));
			if (primaTotal != null) { inc.Prima__c = primaTotal; }
			flotilla.add(inc);
		}
		if (!nuevos.isEmpty()) { insert nuevos; }
		if (!conInciso.isEmpty()) { update conInciso; }
		upsert flotilla;
		return bienes.size();
	}

	// Número de inciso como código del bien de póliza (AssetCode): "0001" → "1"; null si no hay.
	@TestVisible
	private static String codigoInciso(Object inciso) {
		String s = inciso == null ? null : String.valueOf(inciso).trim();
		if (String.isBlank(s)) { return null; }
		if (s.isNumeric()) { s = String.valueOf(Long.valueOf(s)); }
		else if (Pattern.matches('\\d+\\.0+', s)) { s = s.substringBefore('.'); }
		return s.left(255);
	}

	/**
	 * @creation date: 29/10/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Llena el CustomerProperty de un vehículo de flotilla con los datos del PDF: marca, modelo
	 * (versión), año, serie, motor, placas, pasajeros, uso y tipo; el domicilio del asegurado (calle, ciudad, estado,
	 * C.P., México) y en la descripción el vehículo, el asegurado (nombre, RFC, domicilio, contratante, conductor),
	 * las coberturas principales y las primas del inciso.
	 * @param cp: CustomerProperty nuevo o existente
	 * @param v: datos del vehículo
	 * @param poliza: número de la póliza (origen del dato)
	 * @return void
	 */
	private static void llenarVehiculo(CustomerProperty cp, Map<String, Object> v, String poliza) {
		String marca = valorVehiculo(v, 'marca');
		String descripcion = valorVehiculo(v, 'descripcion');
		if (marca != null) { cp.Make = marca.left(255); }
		if (descripcion != null) { cp.ModelName = descripcion.split(',')[0].trim().left(255); }
		Decimal anio = parseMonto(valorVehiculo(v, 'anio'));
		if (anio != null) { cp.MakeYear = anio.intValue(); }
		if (valorVehiculo(v, 'serie') != null) { cp.Vin = valorVehiculo(v, 'serie').toUpperCase(); }
		if (valorVehiculo(v, 'motor') != null) { cp.Motor__c = valorVehiculo(v, 'motor').left(40); }
		if (valorVehiculo(v, 'placas') != null) { cp.RegistrationNumber = valorVehiculo(v, 'placas'); }
		Decimal pasajeros = parseMonto(valorVehiculo(v, 'pasajeros'));
		if (pasajeros != null) { cp.PassengerSeatCapacity = pasajeros.intValue(); }
		if (valorVehiculo(v, 'uso') != null) { cp.Uso__c = valorVehiculo(v, 'uso').left(40); }
		if (valorVehiculo(v, 'tipoVehiculo') != null) { cp.TipoVehiculo__c = valorVehiculo(v, 'tipoVehiculo').left(40); }
		String usoPrincipal = pickPicklist(CustomerProperty.PrimaryUse.getDescribe(), new List<String>{ 'Compañía', 'Company', 'Trabajo' });
		if (usoPrincipal != null) { cp.PrimaryUse = usoPrincipal; }

		// Domicilio del asegurado.
		String calle = valorVehiculo(v, 'calle');
		if (calle != null) { cp.Street = calle.left(255); }
		Map<String, String> lugar = partirCiudadEstado(valorVehiculo(v, 'ciudadEstado'));
		if (String.isNotBlank(lugar.get('ciudad'))) { cp.City = lugar.get('ciudad').left(40); }
		if (valorVehiculo(v, 'cp') != null) { cp.PostalCode = valorVehiculo(v, 'cp'); }
		if (calle != null || valorVehiculo(v, 'cp') != null) {
			String pais = pickPicklist(CustomerProperty.CountryCode.getDescribe(), new List<String>{ 'MX' });
			String estado = lugar.get('estado');
			if (pais != null) {
				cp.CountryCode = pais;
				String codigo = estado == null ? null : pickPicklist(CustomerProperty.StateCode.getDescribe(), new List<String>{ estado });
				if (codigo != null) { cp.StateCode = codigo; }
			} else {
				cp.Country = 'México';
			}
		}
		cp.SourceSystem = ('Póliza ' + poliza).left(255);

		List<String> lineas = new List<String>{ nombreVehiculo(v) };
		Map<String, String> etiquetas = new Map<String, String>{
			'inciso' => 'Inciso', 'serie' => 'Número de serie', 'motor' => 'Número de motor', 'placas' => 'Placas',
			'pasajeros' => 'Pasajeros', 'uso' => 'Uso', 'clave' => 'Clave vehicular', 'tipoCarga' => 'Tipo de carga',
			'asegurado' => 'Asegurado', 'rfc' => 'RFC', 'domicilio' => 'Domicilio', 'cp' => 'C.P.',
			'contratante' => 'Contratante', 'conductor' => 'Conductor', 'tipoValor' => 'Suma asegurada',
			'deducibleDM' => 'Deducible daños materiales %', 'deducibleRT' => 'Deducible robo total %'
		};
		for (String k : etiquetas.keySet()) {
			String valor = valorVehiculo(v, k);
			if (valor != null) { lineas.add(etiquetas.get(k) + ': ' + valor); }
		}
		Map<String, String> montos = new Map<String, String>{
			'responsabilidadCivil' => 'Responsabilidad civil', 'gastosMedicos' => 'Gastos médicos',
			'muerteConductor' => 'Muerte del conductor', 'primaNeta' => 'Prima neta del inciso',
			'gastosExpedicion' => 'Gastos de expedición', 'iva' => 'IVA', 'primaTotal' => 'Prima total del inciso'
		};
		for (String k : montos.keySet()) {
			Decimal valor = parseMonto(valorVehiculo(v, k));
			if (valor != null) { lineas.add(montos.get(k) + ': $' + valor.setScale(2).format()); }
		}
		lineas.add('Póliza: ' + poliza);
		cp.Description = String.join(lineas, '\n').left(32000);
	}

	/**
	 * @creation date: 29/10/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Bien de la póliza al que se ligan sus coberturas: solo si es el único. Con varios bienes
	 * (flotilla o ubicaciones de Daños) las coberturas son de toda la póliza y no se ligan a un inciso.
	 * @param policyId: Id de la InsurancePolicy
	 * @return Id del InsurancePolicyAsset o null
	 */
	private static Id bienUnicoDePoliza(Id policyId) {
		List<InsurancePolicyAsset> bienes = [
			SELECT Id FROM InsurancePolicyAsset WHERE InsurancePolicyId = :policyId ORDER BY CreatedDate ASC LIMIT 2
		];
		return bienes.size() == 1 ? bienes[0].Id : null;
	}

	/**
	 * @creation date: 29/10/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Valor de un dato del vehículo; vacío o "SN" (sin número) se toma como null.
	 * @param v: datos del vehículo
	 * @param k: nombre del dato
	 * @return valor o null
	 */
	private static String valorVehiculo(Map<String, Object> v, String k) {
		String valor = strOf(v.get(k));
		return String.isBlank(valor) || valor.equalsIgnoreCase('SN') || valor.equalsIgnoreCase('S/N') ? null : valor;
	}

	/**
	 * @creation date: 29/10/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Nombre del vehículo para el bien de póliza y el inciso: marca, descripción y año.
	 * @param v: datos del vehículo
	 * @return nombre (ej. "CHEVROLET SILVERADO 1500 CABINA REGULAR, V6... 2008")
	 */
	private static String nombreVehiculo(Map<String, Object> v) {
		List<String> partes = new List<String>();
		for (String k : new List<String>{ 'marca', 'descripcion', 'anio' }) {
			if (valorVehiculo(v, k) != null) { partes.add(valorVehiculo(v, k)); }
		}
		return partes.isEmpty() ? 'Vehículo' : String.join(partes, ' ');
	}

	/**
	 * @creation date: 29/10/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Separa "ZAPOPAN JALISCO" en ciudad y código de estado: el estado es el final más largo que se
	 * reconoce ("CIUDAD DE MEXICO" completo es DF, no "MEXICO"); todo el texto solo cuenta si es el nombre exacto
	 * ("PUEBLA PUEBLA" es ciudad PUEBLA y estado PB).
	 * @param texto: ciudad y estado juntos
	 * @return mapa con ciudad y estado (código)
	 */
	@TestVisible
	private static Map<String, String> partirCiudadEstado(String texto) {
		Map<String, String> r = new Map<String, String>{ 'ciudad' => strOf(texto) };
		if (String.isBlank(texto)) { return r; }
		List<String> palabras = texto.normalizeSpace().split(' ');
		for (Integer i = 0; i < palabras.size(); i++) {
			List<String> fin = new List<String>();
			for (Integer j = i; j < palabras.size(); j++) { fin.add(palabras[j]); }
			String codigo = estadoMexico(String.join(fin, ' '), i > 0);
			if (codigo != null) {
				List<String> ciudad = new List<String>();
				for (Integer j = 0; j < i; j++) { ciudad.add(palabras[j]); }
				r.put('ciudad', String.join(ciudad, ' '));
				r.put('estado', codigo);
				break;
			}
		}
		return r;
	}

	/**
	 * @creation date: 29/10/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Llena el CustomerProperty de una ubicación de Daños con los datos del PDF: domicilio (calle y
	 * colonia, ciudad, estado, C.P., México), pisos (altos + planta baja), sótano, cajones, techo, uso comercial,
	 * giro, suma asegurada (valor) y en la descripción todos los datos del inmueble y la prima del inciso.
	 * @param cp: CustomerProperty nuevo o existente
	 * @param u: datos de la ubicación (con 'partes' = domicilio desglosado)
	 * @param poliza: número de la póliza (origen del dato)
	 * @return void
	 */
	private static void llenarUbicacion(CustomerProperty cp, Map<String, Object> u, String poliza) {
		Map<String, String> partes = (Map<String, String>) u.get('partes');
		String calle = partes.get('calle');
		String colonia = partes.get('colonia');
		cp.Street = (calle + (String.isNotBlank(colonia) ? '\n' + colonia : '')).left(255);
		if (String.isNotBlank(partes.get('municipio'))) { cp.City = partes.get('municipio').left(40); }
		if (String.isNotBlank(partes.get('cp'))) { cp.PostalCode = partes.get('cp'); }
		String pais = pickPicklist(CustomerProperty.CountryCode.getDescribe(), new List<String>{ 'MX' });
		String estado = estadoMexico(partes.get('estado'));
		if (pais != null) {
			cp.CountryCode = pais;
			String codigo = estado == null ? null : pickPicklist(CustomerProperty.StateCode.getDescribe(), new List<String>{ estado });
			if (codigo != null) { cp.StateCode = codigo; }
		} else {
			cp.Country = 'México';
			if (String.isNotBlank(partes.get('estado'))) { cp.State = partes.get('estado').left(80); }
		}
		Decimal pisos = parseMonto(strOf(u.get('pisosAltos')));
		if (pisos != null) { cp.FloorCount = pisos.intValue() + 1; }
		Decimal sotanos = parseMonto(strOf(u.get('sotanos')));
		if (sotanos != null) { cp.IsBasementIncluded = sotanos > 0; }
		Decimal cajones = parseMonto(strOf(u.get('cajones')));
		if (cajones != null) { cp.GarageSpaceCount = cajones.intValue(); }
		String techos = normKey(strOf(u.get('techos')));
		String techo = techos.contains('lamina') || techos.contains('metal') ? 'Tejado metálico'
			: techos.contains('teja') ? 'Tejas de arcilla y hormigón' : null;
		if (techo != null) {
			String valor = pickPicklist(CustomerProperty.RoofType.getDescribe(), new List<String>{ techo });
			if (valor != null) { cp.RoofType = valor; }
		}
		String uso = pickPicklist(CustomerProperty.PrimaryUse.getDescribe(), new List<String>{ 'Compañía', 'Company', 'Trabajo' });
		if (uso != null) { cp.PrimaryUse = uso; }
		String giro = strOf(u.get('giro'));
		if (String.isNotBlank(giro)) { cp.Uso__c = giro.left(40); }
		Decimal suma = parseMonto(strOf(u.get('sumaAsegurada')));
		if (suma != null) { cp.FairMarketValue = suma; }
		cp.SourceSystem = ('Póliza ' + poliza).left(255);

		List<String> lineas = new List<String>{ 'Ubicación' + (String.isNotBlank(giro) ? ' - ' + giro : '') };
		Map<String, String> etiquetas = new Map<String, String>{
			'inciso' => 'Inciso', 'direccion' => 'Domicilio', 'giro' => 'Giro', 'constaDe' => 'Consta de',
			'techos' => 'Techos', 'muros' => 'Muros', 'entrepisos' => 'Entrepisos', 'pisosAltos' => 'Pisos altos',
			'sotanos' => 'Sótanos', 'cajones' => 'Cajones', 'zonaTev' => 'Zona TEV', 'zonaFh' => 'Zona FH',
			'sustanciasExplosivas' => 'Sustancias explosivas', 'sustanciasInflamables' => 'Sustancias inflamables'
		};
		for (String k : etiquetas.keySet()) {
			String v = strOf(u.get(k));
			if (String.isNotBlank(v)) { lineas.add(etiquetas.get(k) + ': ' + v); }
		}
		Map<String, String> montos = new Map<String, String>{
			'sumaAsegurada' => 'Suma asegurada', 'primaNeta' => 'Prima neta del inciso', 'primaTotal' => 'Prima total del inciso'
		};
		for (String k : montos.keySet()) {
			Decimal v = parseMonto(strOf(u.get(k)));
			if (v != null) { lineas.add(montos.get(k) + ': $' + v.setScale(2).format()); }
		}
		lineas.add('Póliza: ' + poliza);
		cp.Description = String.join(lineas, '\n').left(32000);
	}

	/**
	 * @creation date: 29/10/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Desglosa un domicilio mexicano "CALLE 1 Int. 2, COLONIA, C.P. 62370, MUNICIPIO, CIUDAD, ESTADO":
	 * lo anterior al C.P. es calle y colonia (el último tramo); lo posterior, municipio (el primero) y estado (el
	 * último). Sin C.P. todo queda como calle.
	 * @param dir: domicilio
	 * @return mapa con calle, colonia, cp, municipio y estado
	 */
	@TestVisible
	private static Map<String, String> partirDireccion(String dir) {
		Map<String, String> r = new Map<String, String>{ 'calle' => strOf(dir).normalizeSpace() };
		List<String> partes = new List<String>();
		for (String p : strOf(dir).split(',')) {
			if (String.isNotBlank(p)) { partes.add(p.normalizeSpace()); }
		}
		Integer iCp = -1;
		for (Integer i = 0; i < partes.size(); i++) {
			Matcher m = Pattern.compile('(?i)^C\\.?\\s*P\\.?\\s*(\\d{5})$').matcher(partes[i]);
			if (m.find()) { iCp = i; r.put('cp', m.group(1)); break; }
		}
		if (iCp < 0) { return r; }
		List<String> antes = new List<String>();
		for (Integer i = 0; i < iCp; i++) { antes.add(partes[i]); }
		if (antes.size() >= 2) { r.put('colonia', antes.remove(antes.size() - 1)); }
		r.put('calle', String.join(antes, ', '));
		List<String> despues = new List<String>();
		for (Integer i = iCp + 1; i < partes.size(); i++) { despues.add(partes[i]); }
		if (!despues.isEmpty()) {
			r.put('estado', despues[despues.size() - 1]);
			if (despues.size() >= 2) { r.put('municipio', despues[0]); }
		}
		return r;
	}

	/**
	 * @creation date: 29/10/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Código del estado de México (picklist de estados de Salesforce) por su nombre, con variantes
	 * ("CIUDAD DE MÉXICO" -> DF, "ESTADO DE MEXICO" -> ME, "COAHUILA DE ZARAGOZA" -> CO).
	 * @param estado: nombre del estado
	 * @return código o null si no se reconoce
	 */
	@TestVisible
	private static String estadoMexico(String estado) {
		return estadoMexico(estado, true);
	}

	/**
	 * @creation date: 29/10/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Código del estado de México por su nombre; sin permitirPrefijo solo acepta el nombre exacto.
	 * @param estado: nombre del estado
	 * @param permitirPrefijo: true acepta nombres largos que abren con el estado ("COAHUILA DE ZARAGOZA")
	 * @return código o null si no se reconoce
	 */
	private static String estadoMexico(String estado, Boolean permitirPrefijo) {
		String e = normKey(estado).replaceAll('[^a-z ]', ' ').normalizeSpace();
		if (String.isBlank(e)) { return null; }
		Map<String, String> codigos = new Map<String, String>{
			'aguascalientes' => 'AG', 'baja california sur' => 'BS', 'baja california' => 'BC', 'campeche' => 'CM',
			'chiapas' => 'CS', 'chihuahua' => 'CH', 'coahuila' => 'CO', 'colima' => 'CL', 'durango' => 'DG',
			'ciudad de mexico' => 'DF', 'cdmx' => 'DF', 'distrito federal' => 'DF', 'guanajuato' => 'GT',
			'guerrero' => 'GR', 'hidalgo' => 'HG', 'jalisco' => 'JA', 'estado de mexico' => 'ME', 'edo de mexico' => 'ME',
			'edomex' => 'ME', 'mexico' => 'ME', 'michoacan' => 'MI', 'morelos' => 'MO', 'nayarit' => 'NA',
			'nuevo leon' => 'NL', 'oaxaca' => 'OA', 'puebla' => 'PB', 'queretaro' => 'QE', 'quintana roo' => 'QR',
			'san luis potosi' => 'SL', 'sinaloa' => 'SI', 'sonora' => 'SO', 'tabasco' => 'TB', 'tamaulipas' => 'TM',
			'tlaxcala' => 'TL', 'veracruz' => 'VE', 'yucatan' => 'YU', 'zacatecas' => 'ZA'
		};
		if (codigos.containsKey(e)) { return codigos.get(e); }
		if (!permitirPrefijo) { return null; }
		// "COAHUILA DE ZARAGOZA", "MICHOACAN DE OCAMPO", "VERACRUZ DE IGNACIO DE LA LLAVE": el nombre más largo que abre.
		String mejor = null;
		for (String nombre : codigos.keySet()) {
			if (e.startsWith(nombre + ' ') && (mejor == null || nombre.length() > mejor.length())) { mejor = nombre; }
		}
		return mejor == null ? null : codigos.get(mejor);
	}

	/**
	 * @creation date: 29/10/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Llave de una ubicación para compararla: calle y colonia sin acentos, espacios ni signos, más el C.P.
	 * @param calle: calle (o calle y colonia juntas)
	 * @param colonia: colonia (opcional)
	 * @param cp: código postal (opcional)
	 * @return llave
	 */
	/**
	 * @creation date: 01/11/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Llave de una ubicación escrita como texto (la misma con la que se reúsa su CustomerProperty).
	 * @param direccion: domicilio completo.
	 * @return llave normalizada de calle, colonia y CP.
	 */
	public static String llaveDireccion(String direccion) {
		Map<String, String> partes = partirDireccion(direccion == null ? '' : direccion.normalizeSpace());
		return llaveUbicacion(partes.get('calle'), partes.get('colonia'), partes.get('cp'));
	}

	/**
	 * @creation date: 01/11/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Llave de la ubicación guardada en un CustomerProperty (Street y PostalCode).
	 * @param c: CustomerProperty.
	 * @return llave normalizada.
	 */
	public static String llaveBien(CustomerProperty c) {
		return llaveUbicacion(c.Street, null, c.PostalCode);
	}

	private static String llaveUbicacion(String calle, String colonia, String cp) {
		String texto = (calle == null ? '' : calle) + (colonia == null ? '' : colonia);
		return normKey(texto).replaceAll('[^a-z0-9]', '') + '|' + (cp == null ? '' : cp.trim());
	}

	/**
	 * @creation date: 26/10/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Crea o actualiza el CustomerProperty del bien asegurado de una póliza que no es de autos
	 * (mascota, inmueble, persona...). Se identifica por la póliza (SourceSystemIdentifier) para no duplicarlo.
	 * La descripción lleva el bien y sus atributos del PDF; si no hay, "Bien asegurado - <ramo>".
	 * @param pol: Póliza (Id, Name, Ramo__c)
	 * @param accountId: Id de la cuenta del asegurado
	 * @param bien: Objeto "bienAsegurado" del PDF (opcional)
	 * @return Id del CustomerProperty
	 */
	private static Id guardarBienGenerico(InsurancePolicy pol, Id accountId, Map<String, Object> bien) {
		String clave = String.valueOf(pol.Id);
		CustomerProperty cp = null;
		for (CustomerProperty c : [
			SELECT Id FROM CustomerProperty
			WHERE PrimaryOwnerId = :accountId AND SourceSystemIdentifier = :clave LIMIT 1
		]) { cp = c; }
		if (cp == null) {
			cp = new CustomerProperty(PrimaryOwnerId = accountId, SourceSystemIdentifier = clave);
		}
		cp.SourceSystem = ('Póliza ' + pol.Name).left(255);

		String texto = bien != null ? strOf(bien.get('descripcion')) : null;
		List<String> lineas = new List<String>();
		String domicilio = null;
		if (bien != null && bien.get('atributos') instanceof List<Object>) {
			for (Object o : (List<Object>) bien.get('atributos')) {
				if (!(o instanceof Map<String, Object>)) { continue; }
				Map<String, Object> mm = (Map<String, Object>) o;
				String campo = strOf(mm.get('campo'));
				String valor = strOf(mm.get('valor'));
				if (String.isBlank(campo) || String.isBlank(valor)) { continue; }
				lineas.add(campo + ': ' + valor);
				String k = normKey(campo);
				if (domicilio == null && (k.contains('domicilio') || k.contains('direccion') || k.contains('ubicacion'))) {
					domicilio = valor;
				}
			}
		}
		if (String.isBlank(texto)) {
			texto = String.isNotBlank(pol.Ramo__c) ? ('Bien asegurado - ' + pol.Ramo__c) : 'Bien asegurado';
		}
		if (!lineas.isEmpty()) { texto += '\n' + String.join(lineas, '\n'); }
		cp.Description = texto.left(32000);
		if (String.isNotBlank(domicilio)) { cp.Street = domicilio.left(255); }
		upsert cp;
		return cp.Id;
	}

	/**
	 * @creation date: 18/09/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Crea o actualiza las coberturas de la póliza desde el PDF con su suma asegurada, deducible,
	 * prima y la descripción en texto; quita las coberturas de catálogo que quedaron sin valores.
	 * @param policyId: Id de la InsurancePolicy
	 * @param d: Datos del PDF con el arreglo "coberturas"
	 * @return Número de coberturas creadas o actualizadas
	 */
	private static Integer crearCoberturasDesdePdf(Id policyId, Map<String, Object> d) {
		Object covsO = d.get('coberturas');
		if (!(covsO instanceof List<Object>)) { return 0; }
		Set<String> ya = new Set<String>();
		Map<String, InsurancePolicyCoverage> existentes = new Map<String, InsurancePolicyCoverage>();
		for (InsurancePolicyCoverage c : [
			SELECT Id, CoverageName, LimitAmount, DeductibleAmount, PremiumAmount, Description
			FROM InsurancePolicyCoverage WHERE InsurancePolicyId = :policyId
		]) {
			if (String.isNotBlank(c.CoverageName)) {
				ya.add(llaveCobertura(c.CoverageName));
				existentes.put(llaveCobertura(c.CoverageName), c);
			}
		}
		Map<Id, InsurancePolicyCoverage> porActualizar = new Map<Id, InsurancePolicyCoverage>();

		InsurancePolicy pol = [SELECT Id, ProductId, EffectiveDate FROM InsurancePolicy WHERE Id = :policyId LIMIT 1];
		Id assetId = bienUnicoDePoliza(policyId);

		List<InsurancePolicyCoverage> nuevas = new List<InsurancePolicyCoverage>();
		InsurancePolicyCoverage anterior = null;
		for (Object o : (List<Object>) covsO) {
			if (!(o instanceof Map<String, Object>)) { continue; }
			Map<String, Object> m = (Map<String, Object>) o;
			String nombre = strOf(m.get('nombre'));
			if (String.isBlank(nombre)) { continue; }
			// Descarta secciones/roles que no son coberturas (TITULAR, ASEGURADO, etc.).
			if (esRolNoCobertura(nombre)) { continue; }
			String sumaTxt = strOf(m.get('sumaAsegurada'));
			String ded = strOf(m.get('deducible'));
			Decimal suma = parseMonto(sumaTxt);
			Decimal dedMonto = esMontoSimple(ded) ? parseMonto(ded) : null;
			Decimal prima = parseMonto(strOf(m.get('prima')));
			// El texto de la suma se conserva si no es un solo monto en pesos ("USD 5.000 / USD 30.000").
			Boolean sumaConDetalle = suma == null
				|| Pattern.compile('(?i)/|usd|dls|dlls|eur|udi').matcher(sumaTxt).find();
			String descCob = descripcionCobertura(sumaConDetalle ? sumaTxt : null, ded);

			// Renglón de condición (ej. "Franquicia $500" bajo Gastos médicos veterinarios): no es una
			// cobertura, se agrega a la descripción de la cobertura anterior.
			if (esCondicionDeCobertura(nombre)) {
				String valor = String.isNotBlank(sumaTxt) ? sumaTxt : ded;
				if (anterior != null && String.isNotBlank(valor)) {
					String extra = nombre.trim() + ': ' + valor;
					String actual = anterior.Description == null ? '' : anterior.Description;
					if (!actual.containsIgnoreCase(extra)) {
						anterior.Description = (String.isBlank(actual) ? extra : actual + ' | ' + extra).left(255);
						if (anterior.Id != null) { porActualizar.put(anterior.Id, anterior); }
					}
				}
				continue;
			}

			InsurancePolicyCoverage ex = existentes.get(llaveCobertura(nombre));
			if (ex != null) {
				Boolean cambio = false;
				if (ex.LimitAmount == null && suma != null)         { ex.LimitAmount = suma; cambio = true; }
				if (ex.DeductibleAmount == null && dedMonto != null) { ex.DeductibleAmount = dedMonto; cambio = true; }
				if (ex.PremiumAmount == null && prima != null)       { ex.PremiumAmount = prima; cambio = true; }
				if (String.isNotBlank(descCob) && ex.Description != descCob) { ex.Description = descCob; cambio = true; }
				if (cambio) { porActualizar.put(ex.Id, ex); }
				anterior = ex;
				continue;
			}
			if (ya.contains(llaveCobertura(nombre))) { continue; }
			InsurancePolicyCoverage c = new InsurancePolicyCoverage();
			c.InsurancePolicyId = policyId;
			c.CoverageName = nombre.length() > 255 ? nombre.substring(0, 255) : nombre;
			if (suma != null)     { c.LimitAmount = suma; }
			if (dedMonto != null) { c.DeductibleAmount = dedMonto; }
			if (prima != null)    { c.PremiumAmount = prima; }
			if (String.isNotBlank(descCob)) { c.Description = descCob; }
			if (pol.ProductId != null) { c.ProductId = pol.ProductId; }
			if (assetId != null)       { c.InsurancePolicyAssetId = assetId; }
			if (pol.EffectiveDate != null) { asignaFechaFlexible(c, 'EffectiveDate', pol.EffectiveDate.date(), pol.EffectiveDate); }
			ya.add(llaveCobertura(nombre));
			nuevas.add(c);
			anterior = c;
		}
		if (!nuevas.isEmpty()) { insert nuevas; }
		if (!porActualizar.isEmpty()) { update porActualizar.values(); }
		return nuevas.size();
	}

	/**
	 * @creation date: 27/10/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Llave para comparar coberturas: sin acentos, espacios ni signos ("Fianza legal" = "fi anza legal").
	 * @param nombre: Nombre de la cobertura
	 * @return Llave de comparación
	 */
	private static String llaveCobertura(String nombre) {
		// "Cobertura Básica" y "Básica" son la misma cobertura (la IA a veces toma el título de la tabla).
		String llave = normKey(nombre).replaceAll('[^a-z0-9]', '');
		return llave.startsWith('cobertura') && llave.length() > 'cobertura'.length() ? llave.substring('cobertura'.length()) : llave;
	}

	/**
	 * @creation date: 29/09/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Arma la descripción de la cobertura con los valores en texto tal cual la póliza ("Suma
	 * asegurada: AMPARADA | Deducible: 5 %").
	 * @param sumaTxt: Suma asegurada en texto
	 * @param dedTxt: Deducible en texto
	 * @return Descripción; null si no hay valores
	 */
	private static String descripcionCobertura(String sumaTxt, String dedTxt) {
		List<String> partes = new List<String>();
		if (String.isNotBlank(sumaTxt)) { partes.add('Suma asegurada: ' + sumaTxt); }
		if (String.isNotBlank(dedTxt))  { partes.add('Deducible: ' + dedTxt); }
		return partes.isEmpty() ? null : String.join(partes, ' | ').left(255);
	}

	/**
	 * @creation date: 29/09/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Lee un valor ("Deducible", "Suma asegurada") de la descripción de la cobertura.
	 * @param descripcion: Descripción de la cobertura
	 * @param etiqueta: Etiqueta a buscar
	 * @return Valor encontrado; null si no está
	 */
	@TestVisible
	private static String valorDeDescripcion(String descripcion, String etiqueta) {
		if (String.isBlank(descripcion)) { return null; }
		for (String parte : descripcion.split('\\|')) {
			String p = parte.trim();
			if (p.startsWithIgnoreCase(etiqueta + ':')) {
				String v = p.substring(etiqueta.length() + 1).trim();
				return String.isBlank(v) ? null : v;
			}
		}
		return null;
	}

	/**
	 * @creation date: 29/09/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Indica si el deducible es solo un monto (ej. "$5,000") y no trae porcentaje u otras unidades.
	 * @param v: Deducible en texto
	 * @return true si es un monto simple
	 */
	@TestVisible
	private static Boolean esMontoSimple(String v) {
		if (String.isBlank(v)) { return false; }
		String sinMonto = v.replaceAll('[0-9$.,\\s]', '').replaceAll('(?i)mxn|pesos|m\\.n\\.?', '');
		return String.isBlank(sinMonto) && parseMonto(v) != null;
	}

	/**
	 * @creation date: 24/09/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Indica si el texto es una sección o rol de la póliza ("TITULAR", "ASEGURADO"…) y no una
	 * cobertura real.
	 * @param nombre: Nombre de la supuesta cobertura
	 * @return true si no es una cobertura
	 */
	private static Boolean esRolNoCobertura(String nombre) {
		String k = normKey(nombre).replaceAll('\\s+', ' ');
		Set<String> roles = new Set<String>{
			'titular', 'contratante', 'asegurado', 'asegurada', 'asegurado titular',
			'beneficiario', 'beneficiarios', 'conductor', 'conductor habitual',
			'propietario', 'dependiente', 'dependientes', 'contratante/asegurado',
			'datos del asegurado', 'datos del contratante',
			'coberturas', 'asistencias', 'asistencia', 'coberturas y asistencias', 'coberturas adicionales'
		};
		return roles.contains(k);
	}

	/**
	 * @creation date: 26/10/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Indica si el renglón es una condición de la cobertura anterior (Franquicia, Coaseguro, Tope de
	 * coaseguro, Copago) y no una cobertura propia.
	 * @param nombre: Nombre de la supuesta cobertura
	 * @return true si es una condición
	 */
	@TestVisible
	private static Boolean esCondicionDeCobertura(String nombre) {
		String k = normKey(nombre).replaceAll('\\s+', ' ').trim();
		return Pattern.matches('(franquicia|coaseguro|tope de coaseguro|copago)( .{0,20})?', k);
	}

	/**
	 * @creation date: 18/09/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Normaliza una llave de texto: minúsculas y sin acentos ("Número de Serie" → "numero de serie").
	 * @param s: Texto a normalizar
	 * @return Texto normalizado
	 */
	// Valor del primer atributo cuyo nombre (sin acentos ni puntuación) coincide con alguno de los sinónimos, en ese orden.
	// Los vacíos, "null" y "S/N" no cuentan.
	// Primer VIN (17 caracteres, sin I, O ni Q, con al menos un dígito) en el texto; null si no hay.
	@TestVisible
	private static String buscarVin(String texto) {
		if (String.isBlank(texto)) { return null; }
		Matcher m = Pattern.compile('(?i)\\b([A-HJ-NPR-Z0-9]{17})\\b').matcher(texto);
		while (m.find()) {
			String v = m.group(1).toUpperCase();
			if (v.containsAny('0123456789') && !v.isNumeric()) { return v; }
		}
		return null;
	}

	@TestVisible
	private static String attrVehiculo(Map<String, String> atributos, List<String> sinonimos) {
		Map<String, String> limpios = new Map<String, String>();
		for (String k : atributos.keySet()) {
			String v = atributos.get(k);
			if (String.isBlank(v) || v.equalsIgnoreCase('null') || v.equalsIgnoreCase('SN') || v.equalsIgnoreCase('S/N')) { continue; }
			limpios.put(k.replaceAll('[^a-z0-9 ]', ' ').normalizeSpace(), v.trim());
		}
		for (String sin : sinonimos) {
			if (limpios.containsKey(sin)) { return limpios.get(sin); }
		}
		// Nombres compuestos ("No. Serie", "Número de serie / VIN"): el sinónimo como palabra. "tipo" solo exacto
		// (no debe tomar "Tipo de valor" o "Tipo de uso").
		for (String sin : sinonimos) {
			if (sin == 'tipo') { continue; }
			for (String k : limpios.keySet()) {
				if ((' ' + k + ' ').contains(' ' + sin + ' ')) { return limpios.get(k); }
			}
		}
		return null;
	}

	private static String normKey(String s) {
		if (s == null) { return ''; }
		String r = s.toLowerCase();
		r = r.replace('á', 'a').replace('é', 'e').replace('í', 'i').replace('ó', 'o').replace('ú', 'u').replace('ñ', 'n').replace('ü', 'u');
		return r.trim();
	}

	/**
	 * @creation date: 18/09/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Convierte un valor del JSON a texto sin espacios sobrantes.
	 * @param o: Valor a convertir
	 * @return Texto; null si el valor es null
	 */
	private static String strOf(Object o) { return o == null ? null : String.valueOf(o).trim(); }

	/**
	 * @creation date: 18/09/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Extrae el primer número de un texto ("$3,000,000", "150000 USD" → 150000). También acepta el
	 * punto como separador de miles ("USD 5.000" → 5000, "1.496,52" → 1496.52).
	 * @param v: Texto con el monto
	 * @return Monto; null si no hay número
	 */
	@TestVisible
	private static Decimal parseMonto(String v) {
		if (String.isBlank(v)) { return null; }
		Matcher mt = Pattern.compile('[0-9][0-9,]*(\\.[0-9]+)?').matcher(v);
		if (!mt.find()) { return null; }
		Matcher miles = Pattern.compile('[0-9]{1,3}(\\.[0-9]{3})+(,[0-9]{1,2})?(?![0-9.,])').matcher(v);
		if (miles.find() && miles.start() == mt.start()) {
			try { return Decimal.valueOf(miles.group().replace('.', '').replace(',', '.')); } catch (Exception e) {}
		}
		try { return Decimal.valueOf(mt.group().replace(',', '')); } catch (Exception e) {}
		return null;
	}

	/**
	 * @creation date: 27/07/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Une todos los mensajes DML de la excepción en un solo texto.
	 * @param e: Excepción DML
	 * @return Mensajes separados por " | "
	 */
	private static String detalleDml(DmlException e) {
		List<String> partes = new List<String>();
		for (Integer i = 0; i < e.getNumDml(); i++) {
			String m = e.getDmlMessage(i);
			if (String.isNotBlank(m)) { partes.add(m); }
		}
		return partes.isEmpty() ? e.getMessage() : String.join(partes, ' | ');
	}

	/**
	 * @creation date: 31/10/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Bienes de una póliza colectiva a partir de la oportunidad (sin PDF): en Daños / Empresarial una
	 * ubicación por cada renglón de la cotización aceptada; en flotillas un vehículo por cada inciso de la cotización
	 * aceptada (o, si no los tiene, del censo de vehículos). Los incisos del censo con la misma serie se ligan a la
	 * póliza en vez de duplicarse.
	 * @param policyId: Id de la InsurancePolicy
	 * @param oppId: Id de la oportunidad origen
	 * @return {'ubicaciones' => n} o {'vehiculos' => n}; vacío si la póliza no es colectiva de bienes
	 */
	private static Map<String, Object> crearBienesColectivos(Id policyId, Id oppId) {
		Map<String, Object> res = new Map<String, Object>();
		if (policyId == null || oppId == null) { return res; }
		InsurancePolicy pol = [
			SELECT Id, NameInsuredId, SourceOpportunityId, SourceQuoteId, Ramo__c FROM InsurancePolicy WHERE Id = :policyId LIMIT 1
		];
		String ramoKey = normKey(pol.Ramo__c);
		if (ramoKey.contains('dano') || ramoKey.contains('empresarial')) {
			// Las ubicaciones de la cotización aceptada; si no las trae, las del listado de ubicaciones de la oportunidad.
			List<Object> ubicaciones = new List<Object>();
			for (Categoria_Colectiva__c c : pol.SourceQuoteId == null ? new List<Categoria_Colectiva__c>() : [
				SELECT Direccion__c, Suma_Asegurada_Total__c, Prima_Neta__c, Parametros__c FROM Categoria_Colectiva__c
				WHERE Cotizacion__c = :pol.SourceQuoteId AND Direccion__c != null ORDER BY CreatedDate ASC, Id ASC LIMIT 1000
			]) {
				ubicaciones.add(ubicacionColectiva(c, ubicaciones.size() + 1));
			}
			if (ubicaciones.isEmpty()) {
				for (Categoria_Colectiva__c c : MovimientosUbicacionesController.censo(oppId, null)) {
					ubicaciones.add(ubicacionColectiva(c, ubicaciones.size() + 1));
				}
			}
			if (!ubicaciones.isEmpty()) {
				res.put('ubicaciones', guardarUbicacionesDesdePdf(policyId, resolverCuentaDePoliza(pol), ubicaciones));
			}
			return res;
		}
		if (!ramoKey.contains('auto')) { return res; }
		// Vehículos con la prima cotizada; sin cotización con incisos, los del censo de la oportunidad.
		List<Inciso_Flotilla__c> fuente = new List<Inciso_Flotilla__c>();
		if (pol.SourceQuoteId != null) { fuente = incisosColectivos(pol.SourceQuoteId, null); }
		if (fuente.isEmpty()) { fuente = incisosColectivos(null, oppId); }
		if (fuente.size() < 2) { return res; }
		List<Object> vehiculos = new List<Object>();
		for (Inciso_Flotilla__c i : fuente) {
			vehiculos.add(new Map<String, Object>{
				'inciso' => i.Numero_Inciso__c, 'serie' => i.Serie__c, 'descripcion' => i.Descripcion__c, 'anio' => i.Modelo__c,
				'placas' => i.Placas__c, 'uso' => i.Uso__c, 'tipoVehiculo' => i.Tipo_Vehiculo__c, 'clave' => i.Clave_Vehicular__c,
				'tipoValor' => i.Tipo_Valor__c, 'deducibleDM' => i.Deducible_DM__c, 'deducibleRT' => i.Deducible_RT__c,
				'responsabilidadCivil' => i.Responsabilidad_Civil__c, 'gastosMedicos' => i.Gastos_Medicos__c,
				'muerteConductor' => i.Muerte_Conductor__c, 'primaNeta' => i.Prima_Neta__c, 'primaTotal' => i.Prima__c
			});
		}
		res.put('vehiculos', guardarVehiculosDesdePdf(policyId, resolverCuentaDePoliza(pol), oppId, vehiculos));
		return res;
	}

	// Ubicación (renglón de la cotización o del listado de la oportunidad) en el formato de guardarUbicacionesDesdePdf.
	private static Map<String, Object> ubicacionColectiva(Categoria_Colectiva__c c, Integer inciso) {
		return new Map<String, Object>{
			'inciso' => String.valueOf(inciso), 'direccion' => c.Direccion__c, 'giro' => MovimientosUbicacionesController.giro(c),
			'sumaAsegurada' => c.Suma_Asegurada_Total__c, 'primaTotal' => c.Prima_Neta__c
		};
	}

	/**
	 * @creation date: 31/10/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: En una colectiva de bienes (flotilla o ubicaciones) que renueva otra póliza, la liga con su vigencia
	 * anterior («Póliza anterior»). En colectivas de personas lo hace la copia del censo. La liga es informativa: si
	 * falla no rompe la emisión.
	 * @param policyId: Id de la InsurancePolicy
	 * @param resumen: resumen de la emisión (trae 'vehiculos' o 'ubicaciones' si se crearon bienes colectivos)
	 */
	private static void ligarRenovacionBienes(Id policyId, Map<String, Object> resumen) {
		if (!(resumen.get('vehiculos') instanceof Integer) && !(resumen.get('ubicaciones') instanceof Integer)) { return; }
		try {
			InsurancePolicy pol = [SELECT Id, NameInsuredId, Ramo__c, EffectiveDate, PriorPolicyId FROM InsurancePolicy WHERE Id = :policyId LIMIT 1];
			if (CensoColectivoController.ligarPolizaAnterior(pol) != null) { resumen.put('polizaAnterior', 1); }
		} catch (Exception e) { System.debug(LoggingLevel.WARN, 'No se ligó la vigencia anterior: ' + e.getMessage()); }
	}

	/**
	 * @creation date: 31/10/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Incisos de flotilla de una cotización o, si no se indica cotización, los del censo de vehículos
	 * de la oportunidad que aún no están en una póliza.
	 * @param quoteId: cotización (puede ser null)
	 * @param oppId: oportunidad (se usa cuando no hay cotización)
	 * @return incisos ordenados por número de inciso
	 */
	private static List<Inciso_Flotilla__c> incisosColectivos(Id quoteId, Id oppId) {
		String filtro = quoteId != null ? 'Cotizacion__c = :quoteId' : 'Oportunidad__c = :oppId AND Cotizacion__c = null AND Poliza__c = null';
		return Database.query(
			'SELECT Numero_Inciso__c, Serie__c, Descripcion__c, Modelo__c, Placas__c, Uso__c, Tipo_Vehiculo__c, Clave_Vehicular__c, ' +
			'Tipo_Valor__c, Deducible_DM__c, Deducible_RT__c, Responsabilidad_Civil__c, Gastos_Medicos__c, Muerte_Conductor__c, ' +
			'Prima_Neta__c, Prima__c FROM Inciso_Flotilla__c WHERE ' + filtro + ' ORDER BY Numero_Inciso__c ASC NULLS LAST, Id ASC LIMIT 3000'
		);
	}

	/**
	 * @creation date: 31/10/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Coberturas de una póliza colectiva de personas desde las categorías de la cotización aceptada: una
	 * cobertura por categoría con su suma asegurada, deducible, prima y condiciones (plan, coaseguro, tope, tabulador,
	 * nivel hospitalario, territorio) y una por cada cobertura adicional. Es idempotente (por nombre).
	 * @param policyId: Id de la InsurancePolicy
	 * @return Número de coberturas creadas
	 */
	@TestVisible
	private static Integer crearCoberturasCategorias(Id policyId) {
		if (policyId == null) { return 0; }
		InsurancePolicy pol = [SELECT Id, Ramo__c, SourceQuoteId, ProductId, EffectiveDate FROM InsurancePolicy WHERE Id = :policyId LIMIT 1];
		String ramoKey = normKey(pol.Ramo__c);
		if (pol.SourceQuoteId == null || ramoKey.contains('dano') || ramoKey.contains('empresarial') || ramoKey.contains('auto')) { return 0; }
		Set<String> ya = new Set<String>();
		for (InsurancePolicyCoverage c : [SELECT CoverageName FROM InsurancePolicyCoverage WHERE InsurancePolicyId = :policyId AND CoverageName != null]) {
			ya.add(c.CoverageName.toLowerCase());
		}
		Integer largoDesc = Schema.SObjectType.InsurancePolicyCoverage.fields.Description.getLength();
		if (largoDesc == null || largoDesc <= 0) { largoDesc = 255; }
		List<InsurancePolicyCoverage> nuevas = new List<InsurancePolicyCoverage>();
		// Coberturas adicionales -> categorías que las tienen (una sola cobertura por nombre).
		Map<String, List<String>> adicionales = new Map<String, List<String>>();
		for (Categoria_Colectiva__c c : [
			SELECT Name, Plan__c, Suma_Asegurada__c, Suma_Asegurada_Total__c, Deducible__c, Coaseguro__c, Tope_Coaseguro__c, Tabulador__c,
				Nivel_Hospitalario__c, Territorio__c, Coberturas_Adicionales__c, Prima_Neta__c, Asegurados__c
			FROM Categoria_Colectiva__c WHERE Cotizacion__c = :pol.SourceQuoteId ORDER BY CreatedDate ASC, Id ASC LIMIT 200
		]) {
			String nombre = ('Categoría ' + c.Name + (String.isNotBlank(c.Plan__c) ? ' - Plan ' + c.Plan__c : '')).left(255);
			if (!ya.contains(nombre.toLowerCase())) {
				List<String> det = new List<String>();
				agregarDetalle(det, 'Suma asegurada', c.Suma_Asegurada__c);
				agregarDetalle(det, 'Deducible', c.Deducible__c);
				agregarDetalle(det, 'Coaseguro', c.Coaseguro__c);
				agregarDetalle(det, 'Tope de coaseguro', c.Tope_Coaseguro__c);
				agregarDetalle(det, 'Tabulador', c.Tabulador__c);
				agregarDetalle(det, 'Nivel hospitalario', c.Nivel_Hospitalario__c);
				agregarDetalle(det, 'Territorio', c.Territorio__c);
				if (c.Asegurados__c != null) { det.add('Asegurados: ' + c.Asegurados__c.intValue()); }
				if (c.Suma_Asegurada_Total__c != null) { det.add('Suma asegurada total: ' + c.Suma_Asegurada_Total__c.format()); }
				InsurancePolicyCoverage cob = coberturaColectiva(pol, nombre, String.join(det, ' · ').left(largoDesc));
				cob.LimitAmount = montoExacto(c.Suma_Asegurada__c);
				cob.DeductibleAmount = montoExacto(c.Deducible__c);
				if (c.Prima_Neta__c != null) { cob.PremiumAmount = c.Prima_Neta__c; }
				nuevas.add(cob);
				ya.add(nombre.toLowerCase());
			}
			if (String.isNotBlank(c.Coberturas_Adicionales__c)) {
				for (String a : c.Coberturas_Adicionales__c.split('\n')) {
					String k = a.normalizeSpace().left(255);
					if (String.isBlank(k)) { continue; }
					if (!adicionales.containsKey(k)) { adicionales.put(k, new List<String>()); }
					adicionales.get(k).add(c.Name);
				}
			}
		}
		for (String a : adicionales.keySet()) {
			if (ya.contains(a.toLowerCase())) { continue; }
			nuevas.add(coberturaColectiva(pol, a, ('Cobertura adicional. Categorías: ' + String.join(adicionales.get(a), ', ')).left(largoDesc)));
			ya.add(a.toLowerCase());
		}
		if (!nuevas.isEmpty()) { insert nuevas; }
		return nuevas.size();
	}

	/**
	 * @creation date: 31/10/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Cobertura nueva de la póliza con producto y fecha de inicio de la póliza.
	 * @param pol: póliza (ProductId, EffectiveDate)
	 * @param nombre: nombre de la cobertura
	 * @param descripcion: detalle
	 * @return cobertura sin insertar
	 */
	private static InsurancePolicyCoverage coberturaColectiva(InsurancePolicy pol, String nombre, String descripcion) {
		InsurancePolicyCoverage c = new InsurancePolicyCoverage(InsurancePolicyId = pol.Id, CoverageName = nombre);
		if (String.isNotBlank(descripcion)) { c.Description = descripcion; }
		if (pol.ProductId != null) { c.ProductId = pol.ProductId; }
		if (pol.EffectiveDate != null) { asignaFechaFlexible(c, 'EffectiveDate', pol.EffectiveDate.date(), pol.EffectiveDate); }
		return c;
	}

	/**
	 * @creation date: 31/10/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Agrega "Etiqueta: valor" a la lista si el valor no está vacío.
	 * @param det: lista de detalles
	 * @param etiqueta: nombre del dato
	 * @param valor: valor
	 * @return void
	 */
	private static void agregarDetalle(List<String> det, String etiqueta, String valor) {
		if (String.isNotBlank(valor)) { det.add(etiqueta + ': ' + valor.normalizeSpace()); }
	}

	/**
	 * @creation date: 31/10/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Monto solo si el texto es una cantidad ("$20,000,000", "15000 MXN"); textos como "24 meses de
	 * sueldo" o "10%" no son un monto.
	 * @param v: texto
	 * @return monto o null
	 */
	@TestVisible
	private static Decimal montoExacto(String v) {
		if (String.isBlank(v)) { return null; }
		String t = v.normalizeSpace().toUpperCase().removeEnd('M.N.').removeEnd('MXN').removeEnd('PESOS').trim();
		if (!Pattern.matches('\\$?\\s*[0-9][0-9.,]*', t)) { return null; }
		return parseMonto(t);
	}
}
