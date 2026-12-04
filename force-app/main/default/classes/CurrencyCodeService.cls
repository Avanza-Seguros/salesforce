/**
 *   @name: CurrencyCodeService
 *   @version: 1.0
 *   @creation date: 01/12/2026
 *   @author: Javier Torres - Volestra
 *   @description: Tabla única de equivalencias de moneda. Cada aseguradora y cada canal escriben la moneda a su
 *                 manera («PESOS», «M.N.», «Dólares americanos», «MXV»…); aquí todo se lleva a uno de los tres
 *                 códigos que maneja la cobranza: MXN, USD o UDI. No distingue mayúsculas, acentos, espacios ni
 *                 signos. La usan el alta de la póliza, la carga masiva, el canal de pólizas y el canal de pagos.
 */
public with sharing class CurrencyCodeService {
	public static final String MXN = 'MXN';
	public static final String USD = 'USD';
	public static final String UDI = 'UDI';

	// Claves sin acentos, en mayúsculas y solo letras.
	private static final Map<String, String> CODE_BY_KEY = new Map<String, String>{
		'MXN' => MXN,
		'MXP' => MXN,
		'MN' => MXN,
		'PESO' => MXN,
		'PESOS' => MXN,
		'PESOMEXICANO' => MXN,
		'PESOSMEXICANOS' => MXN,
		'MONEDANACIONAL' => MXN,
		'NACIONAL' => MXN,
		'PESOSMXN' => MXN,
		'USD' => USD,
		'US' => USD,
		'DLS' => USD,
		'DLLS' => USD,
		'DLL' => USD,
		'DOLAR' => USD,
		'DOLARES' => USD,
		'DOLARAMERICANO' => USD,
		'DOLARESAMERICANOS' => USD,
		'DOLARESUSD' => USD,
		'UDI' => UDI,
		'UDIS' => UDI,
		'MXV' => UDI
	};

	/**
	 * @description: Código de la moneda (MXN, USD o UDI).
	 * @param value: Moneda tal como llega.
	 * @return String El código, o null si viene vacía o no es una de las tres.
	 */
	public static String normalize(String value) {
		if (String.isBlank(value)) {
			return null;
		}
		return CODE_BY_KEY.get(keyOf(value));
	}

	/**
	 * @description: Texto para comparar dos monedas: el código si se reconoce; si no, el texto limpio, para que
	 *               dos valores desconocidos distintos no pasen por iguales.
	 * @param value: Moneda tal como llega.
	 * @return String Código o texto limpio; null si viene vacía.
	 */
	public static String comparable(String value) {
		if (String.isBlank(value)) {
			return null;
		}
		String code = normalize(value);
		return code != null ? code : keyOf(value);
	}

	/**
	 * @description: Si dos monedas informadas son distintas. Si falta alguna, no se puede decir que lo sean.
	 * @param first: Una moneda.
	 * @param second: La otra.
	 * @return Boolean true solo si las dos vienen y no son la misma.
	 */
	public static Boolean differ(String first, String second) {
		String a = comparable(first);
		String b = comparable(second);
		return a != null && b != null && a != b;
	}

	private static String keyOf(String value) {
		String text = value.trim().toUpperCase();
		Map<String, String> accents = new Map<String, String>{
			'Á' => 'A',
			'É' => 'E',
			'Í' => 'I',
			'Ó' => 'O',
			'Ú' => 'U',
			'Ü' => 'U',
			'Ñ' => 'N'
		};
		for (String accent : accents.keySet()) {
			text = text.replace(accent, accents.get(accent));
		}
		return text.replaceAll('[^A-Z]', '');
	}
}
