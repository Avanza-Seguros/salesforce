/**
 * @creation date: 30/11/2026
 * @author: Sergio Uribe Toledo - Volestra
 * @description: Pruebas de PlantillaCorreo: marcadores sin importar mayúsculas, valores para ligas, filas que se repiten,
 *               secciones que solo aparecen con valor, imágenes y ligas de la carpeta Correos Avanza e imágenes sin liga.
 */
@isTest
private class PlantillaCorreoTest {

	@isTest
	static void marcadoresYLigas() {
		Map<String, String> v = new Map<String, String>{ 'NOMBRE' => 'José <Pérez>', 'poliza' => 'POL 1' };
		Test.startTest();
		String html = PlantillaCorreo.llenar('Hola {{Nombre}} {{ POLIZA }} <a href="mailto:x?subject={{POLIZA_URL}}">{{LINK_RED}}</a>{{OTRO}}', v, null, true);
		String asunto = PlantillaCorreo.llenar('{{nombre}}, tu póliza', v, null, false);
		Test.stopTest();
		Assert.areEqual('Hola José &lt;Pérez&gt; POL 1 <a href="mailto:x?subject=POL%201">#</a>', html);
		Assert.areEqual('José <Pérez>, tu póliza', asunto);
		Assert.areEqual('Sin marcadores', PlantillaCorreo.llenar('Sin marcadores', v, null, true));
		Assert.isNull(PlantillaCorreo.llenar(null, v, null, true));
	}

	@isTest
	static void filasYSecciones() {
		String t = '<table><!-- REPETIR:CAMBIO --><tr><td>{{DATO}}</td><td>{{ANTES}}</td><td>{{POLIZA}}</td>'
			+ '<!-- SI:NOTA --><td>{{NOTA}}</td><!-- FIN:NOTA --></tr><!-- FIN:CAMBIO --></table>'
			+ '<!-- SI:PLAN --><p>{{PLAN}}</p><!-- FIN:PLAN --><!-- SI:ENDOSO --><p>{{ENDOSO}}</p><!-- FIN:ENDOSO -->';
		Map<String, List<Map<String, String>>> filas = new Map<String, List<Map<String, String>>>{ 'CAMBIO' => new List<Map<String, String>>{
			new Map<String, String>{ 'DATO' => 'Nombre', 'ANTES' => 'A', 'NOTA' => 'n1' },
			new Map<String, String>{ 'DATO' => 'RFC', 'ANTES' => '' } } };
		Test.startTest();
		String html = PlantillaCorreo.llenar(t, new Map<String, String>{ 'POLIZA' => 'P1', 'PLAN' => 'Plan Alfa' }, filas, true);
		String sinFilas = PlantillaCorreo.llenar(t, new Map<String, String>(), null, true);
		Test.stopTest();
		Assert.areEqual('<table><tr><td>Nombre</td><td>A</td><td>P1</td><td>n1</td></tr><tr><td>RFC</td><td></td><td>P1</td></tr></table>'
			+ '<p>Plan Alfa</p>', html);
		Assert.areEqual('<table></table>', sinFilas, 'Sin filas ni valores no queda nada de los bloques');
	}

	@isTest
	static void imagenesYLigasDeCorreosAvanza() {
		Document img = new Document(Name = 'Logo prueba', DeveloperName = 'Correo_GMM_Logo_Prueba_X1', FolderId = UserInfo.getUserId(),
			IsPublic = true, Body = Blob.valueOf('png'), ContentType = 'image/png', Type = 'png');
		Document liga = new Document(Name = 'Liga prueba', DeveloperName = 'Correo_GMM_Liga_Video_Prueba_X1', FolderId = UserInfo.getUserId(),
			IsPublic = true, Url = 'https://avanza.test/video?a=1&b=2');
		System.runAs(new User(Id = UserInfo.getUserId())) { insert new List<Document>{ img, liga }; }
		String t = '<img src="{{IMG_LOGO_PRUEBA_X1}}"><img src="{{IMG_NO_EXISTE}}" alt="x">'
			+ '<!-- SI:LINK_VIDEO_PRUEBA_X1 --><a href="{{LINK_VIDEO_PRUEBA_X1}}">Ver</a><!-- FIN:LINK_VIDEO_PRUEBA_X1 -->'
			+ '<!-- SI:IMG_NO_EXISTE -->oculto<!-- FIN:IMG_NO_EXISTE -->';
		Test.startTest();
		String html = PlantillaCorreo.llenar(t, null, null, true);
		Test.stopTest();
		Assert.isTrue(html.contains('servlet.ImageServer?id=' + String.valueOf(img.Id).left(15)), html);
		Assert.isFalse(html.contains('alt="x"'), 'La imagen sin liga se quita');
		Assert.isTrue(html.contains('<a href="https://avanza.test/video?a=1&b=2">Ver</a>'), html);
		Assert.isFalse(html.contains('oculto'));
	}

	@isTest
	static void filaDeCambioYFecha() {
		Map<String, String> f = PlantillaCorreo.filaCambio('Correo: a@b.test → c@d.test');
		Assert.areEqual('Correo', f.get('DATO'));
		Assert.areEqual('a@b.test', f.get('ANTES'));
		Assert.areEqual('c@d.test', f.get('AHORA'));
		Assert.areEqual('Se actualizó', PlantillaCorreo.filaCambio('Se actualizó').get('DATO'));
		Assert.areEqual('', PlantillaCorreo.filaCambio(null).get('DATO'));
		Assert.areEqual('05/01/2026', PlantillaCorreo.fecha(Date.newInstance(2026, 1, 5)));
		Assert.areEqual('', PlantillaCorreo.fecha(null));
		Assert.areEqual('Hola {{X}}', PlantillaCorreo.mayusculas('Hola {{ x }}'));
	}
}
