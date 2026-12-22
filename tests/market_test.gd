extends Node
## Marketplace module tests (offline): JSON path engine, HTTP helpers, every adapter type with
## fixture snippets, download state machine with a fake transport, queue persistence, watched
## folder logic, credits export, sources file, headless smoke of the view.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/market_test.gd

var failures := 0
var _tmp := ""


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if a != b:
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, str(a), str(b)])


func run() -> void:
	MarketListing.offline = true
	_tmp = App.cache_dir("market_test")
	test_path()
	test_proto()
	test_rss_itch()
	test_rss_generic_and_atom()
	test_json_map_tta()
	test_json_map_woocommerce()
	test_json_map_wikimedia()
	test_github_releases()
	test_dmc_index()
	test_opengraph_manual_robots()
	test_requests()
	test_pkg_helpers()
	test_engine_basic_and_resume()
	test_engine_redirects()
	test_engine_checksum_retry()
	test_engine_pause_cancel()
	test_folder_watch()
	test_credits()
	test_sources_file()
	test_thumbs_decode()
	test_svg_untrusted()
	test_multi_file_model()
	test_multi_file_adapters()
	test_credits_groups()
	test_i18n_de()
	await test_listing_cache_and_local()
	await test_downloads_autoload()
	await test_thumb_tasks_joined()
	await test_multi_file_downloads()
	await test_browser_only_downloads()
	await test_credits_starter_library()
	await test_view()
	await test_browser_view()
	print("market_test: %s" % ("FAILED (%d)" % failures if failures > 0 else "ok"))

# ================================================================ i18n

func test_i18n_de() -> void:
	I18n.setup("de")
	eq(I18n.t("Queued"), "Wartet", "i18n de: download state")
	eq(I18n.t("Free##price"), "Kostenlos", "i18n de: context key")
	eq(MarketPkg.price_text({"price": {"amount": 4.5, "currency": "USD"}}), "4,50 USD", "i18n de: decimal separator")
	eq(MarketDownloadsPanel.status_text({"state": "downloading", "bytes": 0, "total": -1, "eta": 6.0}), "Lädt · noch 0:06 min", "i18n de: status text")
	eq(MarketSourceDialog.validate(MarketSources.normalize({"id": "a", "type": "rss", "url": ""})), "Bitte eine Adresse angeben.", "i18n de: dialog validation")
	check(MarketCredits.build_markdown([]).begins_with("# Quellenangaben"), "i18n de: credits heading")
	var missing := I18n.missing("de", PackedStringArray(["Pause all", "Clear finished", "API key missing", "Too many redirects"]))
	eq(missing.size(), 0, "i18n de: representative keys translated")
	I18n.setup("en")
	eq(I18n.t("Queued"), "Queued", "i18n: back to English")
	eq(MarketPkg.price_text({"price": {"amount": 0.0}}), "Free", "i18n: context suffix stripped in English")

# ================================================================ json path

func test_path() -> void:
	var d := {"a": {"b": [{"n": "x", "v": 1.0}, {"n": "y", "v": 2.5}]}, "s": "hello", "e": "", "m": {"k1": {"t": "A"}, "k2": {"t": "B"}}, "num": 12.0}
	eq(MarketPath.get_value(d, "s"), "hello", "path: key")
	eq(MarketPath.get_value(d, "a.b[0].n"), "x", "path: index")
	eq(MarketPath.get_value(d, "a.b.1.n"), "y", "path: dotted index")
	eq(MarketPath.get_value(d, "a.b[-1].n"), "y", "path: negative index")
	eq(MarketPath.get_value(d, "a.b.*.n"), ["x", "y"], "path: wildcard")
	eq(MarketPath.get_value(d, "m.*.t"), ["A", "B"], "path: wildcard over dictionary values")
	eq(MarketPath.get_value(d, "e|missing|s"), "hello", "path: alternatives skip empty")
	eq(MarketPath.get_value(d, "a.zz.q"), null, "path: missing -> null")
	eq(MarketPath.get_value(d, "a.b[7]"), null, "path: index out of range")
	eq(MarketPath.field(d, "=fixed"), "fixed", "field: literal")
	eq(MarketPath.field(d, "https://x/{s}/{num}.zip"), "https://x/hello/12.zip", "field: template (whole float without .0)")
	eq(MarketPath.render("q={query}&p={page}", {}, {"query": "a b&c", "page": 2}, true), "q=a%20b%26c&p=2", "render: url encoding")
	eq(MarketPath.to_list("a, b ,c"), ["a", "b", "c"], "to_list: split string")
	eq(MarketPath.to_list([["a"], "b", 3.0]), ["a", "b", "3"], "to_list: nested")
	eq(MarketPath.to_number("4,99 €"), 4.99, "to_number: german decimal")
	eq(MarketPath.to_text(2.5), "2.5", "to_text float")
	check(MarketPath.is_empty_value([]) and MarketPath.is_empty_value("") and not MarketPath.is_empty_value(0.0), "is_empty_value")

# ================================================================ http helpers

func test_proto() -> void:
	var u := MarketDlProto.parse_url("https://Example.org:8443/a/b.zip?x=1#frag")
	check(u["ok"] and u["host"] == "example.org" and u["port"] == 8443 and u["path"] == "/a/b.zip?x=1" and u["tls"], "parse_url full")
	eq(MarketDlProto.parse_url("http://h")["path"], "/", "parse_url: empty path")
	eq(MarketDlProto.parse_url("http://h?x=1")["path"], "/?x=1", "parse_url: query without path")
	check(not MarketDlProto.parse_url("ftp://h/x")["ok"] and not MarketDlProto.parse_url("nonsense")["ok"], "parse_url rejects other schemes")
	var base := "https://h.org/dir/sub/file.zip?token=1"
	eq(MarketDlProto.resolve_redirect(base, "https://cdn.org/x"), "https://cdn.org/x", "redirect absolute")
	eq(MarketDlProto.resolve_redirect(base, "//cdn.org/x"), "https://cdn.org/x", "redirect protocol-relative")
	eq(MarketDlProto.resolve_redirect(base, "/root/x.zip"), "https://h.org/root/x.zip", "redirect root-relative")
	eq(MarketDlProto.resolve_redirect(base, "other.zip?a=b"), "https://h.org/dir/sub/other.zip?a=b", "redirect path-relative")
	eq(MarketDlProto.resolve_redirect(base, "../up.zip"), "https://h.org/dir/up.zip", "redirect dot-dot")
	eq(MarketDlProto.resolve_redirect(base, "?page=2"), "https://h.org/dir/sub/file.zip?page=2", "redirect query-only")
	eq(MarketDlProto.resolve_redirect("http://h.org:8080/a", "/b"), "http://h.org:8080/b", "redirect keeps port")
	check(MarketDlProto.redirect_allowed("https://a/x", "https://b/y") and MarketDlProto.redirect_allowed("http://a/x", "https://b/y"), "redirect allowed")
	check(not MarketDlProto.redirect_allowed("https://a/x", "http://b/y"), "redirect https->http refused")
	var cr := MarketDlProto.parse_content_range("bytes 100-999/1000")
	check(cr["ok"] and cr["start"] == 100 and cr["end"] == 999 and cr["total"] == 1000, "content-range")
	cr = MarketDlProto.parse_content_range("bytes */1234")
	check(cr["ok"] and cr["start"] == -1 and cr["total"] == 1234, "content-range unsatisfied")
	cr = MarketDlProto.parse_content_range("bytes 5-9/*")
	check(cr["ok"] and cr["total"] == -1, "content-range unknown total")
	check(not MarketDlProto.parse_content_range("items 1-2/3")["ok"], "content-range wrong unit")
	eq(MarketDlProto.parse_retry_after("120", 0.0), 120.0, "retry-after seconds")
	var t := MarketDlProto.parse_http_date("Wed, 21 Oct 2015 07:28:00 GMT")
	eq(t, 1445412480, "http date")
	eq(MarketDlProto.parse_retry_after("Wed, 21 Oct 2015 07:28:00 GMT", 1445412450.0), 30.0, "retry-after date")
	eq(MarketDlProto.parse_retry_after("soon", 0.0), -1.0, "retry-after invalid")
	eq([MarketDlProto.backoff_ms(0), MarketDlProto.backoff_ms(1), MarketDlProto.backoff_ms(3), MarketDlProto.backoff_ms(12)], [1000, 2000, 8000, 60000], "backoff")
	check(MarketDlProto.is_retryable(503) and MarketDlProto.is_retryable(429) and not MarketDlProto.is_retryable(404), "retryable codes")
	var h := MarketDlProto.build_headers(["X-Key: 1", "Range: bytes=0-5", "broken"], 500, "\"etag1\"")
	check(h.has("Range: bytes=500-") and h.has("If-Range: \"etag1\"") and h.has("X-Key: 1") and not h.has("Range: bytes=0-5") and not h.has("broken"), "build_headers resume")
	check(str(h[0]).begins_with("User-Agent: TableImp/"), "honest user agent")
	h = MarketDlProto.build_headers([], 0, "\"etag1\"")
	check(not ", ".join(h).contains("Range"), "build_headers: no range at offset 0")
	eq(MarketDlProto.validator_of("W/\"weak\"", "Mon, 01 Jan 2024 00:00:00 GMT"), "Mon, 01 Jan 2024 00:00:00 GMT", "weak etag not used for If-Range")
	eq(MarketDlProto.filename_from_disposition("attachment; filename=\"my pack.zip\""), "my pack.zip", "disposition plain")
	eq(MarketDlProto.filename_from_disposition("attachment; filename=x.zip; filename*=UTF-8''W%C3%A4lder.zip"), "Wälder.zip", "disposition rfc5987")
	eq(MarketDlProto.filename_from_url("https://h/a/My%20Map.png?dl=1"), "My Map.png", "filename from url")
	eq(MarketDlProto.sanitize_filename("../..\\evil:name?.zip"), "_.._evil_name_.zip", "sanitize filename")

# ================================================================ adapters

const ITCH_RSS := """<?xml version="1.0" encoding="UTF-8"?>
<rss version="2.0"><channel><title>Latest free game assets tagged battlemap</title>
<item><guid>https://franzwarm.itch.io/sea-ghost-map-pack</guid>
<title><![CDATA[The Sea Ghost Map Pack [Free]]]></title><plainTitle>The Sea Ghost Map Pack</plainTitle>
<imageurl>https://img.itch.zone/aW1n/315x250%23c/3fQuLJ.jpg</imageurl><price>$0.00</price><currency>USD</currency>
<link>https://franzwarm.itch.io/sea-ghost-map-pack</link>
<description><![CDATA[<p>Explore the <b>secrets</b> of the pirate ship!</p>]]></description>
<pubDate>Fri, 04 Dec 2026 10:00:00 GMT</pubDate><createDate>Fri, 04 Dec 2026 10:00:00 GMT</createDate><updateDate>Sat, 05 Dec 2026 10:00:00 GMT</updateDate></item>
<item><guid>https://maker.itch.io/paid-maps</guid><title>Paid Maps [$4.50]</title><plainTitle>Paid Maps</plainTitle>
<imageurl>https://img.itch.zone/b.png</imageurl><price>$4.50</price><currency>USD</currency>
<link>https://maker.itch.io/paid-maps</link><description>Maps &amp; more</description></item>
</channel></rss>"""

func test_rss_itch() -> void:
	var src := MarketSources.normalize({"id": "itch", "name": "itch", "type": "rss", "dialect": "itch", "url": "https://itch.io/x.xml", "content_types": ["map"], "per_page": 2})
	var res := MarketAdapters.parse(src, ITCH_RSS, {"page": 1})
	var pk: Array = res["packages"]
	eq(pk.size(), 2, "itch: item count")
	if pk.size() < 2:
		return
	var p: Dictionary = pk[0]
	eq(p["id"], "itch:https://franzwarm.itch.io/sea-ghost-map-pack", "itch: id")
	eq(p["title"], "The Sea Ghost Map Pack", "itch: plainTitle preferred")
	eq(p["thumbnail_url"], "https://img.itch.zone/aW1n/315x250%23c/3fQuLJ.jpg", "itch: imageurl")
	eq(p["description"], "Explore the secrets of the pirate ship!", "itch: CDATA description stripped")
	eq(p["author"], "franzwarm", "itch: author from subdomain")
	check(MarketPkg.is_free(p) and MarketPkg.price_text(p) == "Free", "itch: free price")
	eq(p["detail_url"], "https://franzwarm.itch.io/sea-ghost-map-pack/data.json", "itch: detail url")
	check(p["requires_login"] and MarketPkg.direct_downloads(p).is_empty(), "itch: no direct download")
	eq(p["content_types"], ["map"], "itch: source content types")
	check(str(p["updated"]).begins_with("Sat, 05 Dec"), "itch: updateDate")
	eq(MarketPkg.price_text(pk[1]), "4.50 USD", "itch: paid price")
	eq(pk[1]["description"], "Maps & more", "itch: entity decoding")
	check(res["has_more"], "itch: has_more when page is full")
	check(MarketAdapters.capabilities(src)["paging"] and not MarketAdapters.capabilities(src)["direct_download"], "itch: capabilities")
	eq(MarketAdapters.request_for(src, "", 3)["url"], "https://itch.io/x.xml?page=3", "itch: page url")
	check(not str(MarketAdapters.parse(src, "<html><body>nope</body></html>")["error"]).is_empty(), "rss: html is rejected")


const PLAIN_RSS := """<rss version="2.0" xmlns:media="http://search.yahoo.com/mrss/" xmlns:dc="http://purl.org/dc/elements/1.1/"><channel>
<item><title>Tavern Loop</title><link>https://sounds.example/tavern</link><guid isPermaLink="false">tav-1</guid>
<dc:creator>Jo</dc:creator><category>Ambience</category><category>Tavern</category>
<description>&lt;img src="https://sounds.example/t.jpg"&gt; Cosy loop</description>
<enclosure url="https://sounds.example/files/tavern.ogg" type="audio/ogg" length="2048"/></item>
<item><title>Map Pack</title><link>https://maps.example/p</link>
<media:thumbnail url="https://maps.example/thumb.png"/>
<enclosure url="https://maps.example/pack.zip" type="application/zip" length="1000"/></item>
</channel></rss>"""

const ATOM := """<feed xmlns="http://www.w3.org/2005/Atom"><title>F</title>
<entry><title>Atom Entry</title><id>tag:example,2026:1</id><link rel="alternate" href="https://atom.example/e1"/>
<link rel="enclosure" href="https://atom.example/e1.zip" type="application/zip" length="77"/>
<author><name>Ada</name></author><updated>2026-11-01T00:00:00Z</updated><summary>Short</summary><category term="maps"/></entry></feed>"""

func test_rss_generic_and_atom() -> void:
	var src := MarketSources.normalize({"id": "f", "name": "Feed", "type": "rss", "url": "https://x/feed"})
	var pk: Array = MarketAdapters.parse(src, PLAIN_RSS)["packages"]
	eq(pk.size(), 2, "rss: count")
	if pk.size() == 2:
		var a: Dictionary = pk[0]
		eq(a["id"], "f:tav-1", "rss: guid id")
		eq(a["author"], "Jo", "rss: dc:creator")
		eq(a["tags"], ["Ambience", "Tavern"], "rss: categories")
		eq(a["thumbnail_url"], "https://sounds.example/t.jpg", "rss: first img of description")
		eq(a["description"], "Cosy loop", "rss: description text")
		eq((a["download_urls"] as Array).size(), 1, "rss: enclosure download")
		eq(a["download_urls"][0]["size"], 2048, "rss: enclosure length")
		eq(a["audio_preview_url"], "https://sounds.example/files/tavern.ogg", "rss: audio preview")
		check((a["content_types"] as Array).has("sound"), "rss: guessed sound type")
		eq(pk[1]["thumbnail_url"], "https://maps.example/thumb.png", "rss: media:thumbnail")
		eq(pk[1]["download_urls"][0]["filename"], "pack.zip", "rss: zip enclosure")
	check(not MarketAdapters.capabilities(src)["paging"] and MarketAdapters.capabilities(src)["direct_download"], "rss: capabilities")
	pk = MarketAdapters.parse(src, ATOM)["packages"]
	eq(pk.size(), 1, "atom: count")
	if pk.size() == 1:
		eq(pk[0]["title"], "Atom Entry", "atom: title")
		eq(pk[0]["page_url"], "https://atom.example/e1", "atom: alternate link")
		eq(pk[0]["author"], "Ada", "atom: author/name")
		eq(pk[0]["tags"], ["maps"], "atom: category term")
		eq(pk[0]["download_urls"][0]["url"], "https://atom.example/e1.zip", "atom: enclosure link")
		eq(pk[0]["updated"], "2026-11-01T00:00:00Z", "atom: updated")


const TTA := """{"tracks":[
{"key":536,"track_title":"Battle Cleric","track_type":"ambience + music","track_genre":["music","fantasy"],"flavor_text":"A few well-chosen prayers.","link":"https://sounds.tabletopaudio.com/536_Battle_Cleric.mp3","small_image":"https://images.tabletopaudio.com/battle-cleric.jpg","large_image":"https://images.tabletopaudio.com/battle-cleric-l.jpg","new":"true","tags":["priest","army"]},
{"key":12,"track_title":"Dark Forest","track_type":"ambience","track_genre":["nature"],"flavor_text":"","link":"https://sounds.tabletopaudio.com/12_Dark_Forest.mp3","small_image":"","large_image":"https://images.tabletopaudio.com/df.jpg","tags":[]}]}"""

func _default(id: String) -> Dictionary:
	return MarketSources.find(MarketSources.defaults(), id)


func test_json_map_tta() -> void:
	var src := _default("tabletop-audio")
	check(not src.is_empty(), "default source tabletop-audio exists")
	var res := MarketAdapters.parse(src, TTA)
	var pk: Array = res["packages"]
	eq(pk.size(), 2, "tta: count")
	if pk.size() < 2:
		return
	var p: Dictionary = pk[0]
	eq(p["id"], "tabletop-audio:536", "tta: id from numeric key")
	eq(p["title"], "Battle Cleric", "tta: title")
	eq(p["thumbnail_url"], "https://images.tabletopaudio.com/battle-cleric.jpg", "tta: thumbnail")
	eq(p["preview_urls"], ["https://images.tabletopaudio.com/battle-cleric-l.jpg"], "tta: preview")
	eq(p["download_urls"][0]["url"], "https://sounds.tabletopaudio.com/536_Battle_Cleric.mp3", "tta: mp3 download")
	eq(p["download_urls"][0]["filename"], "536_Battle_Cleric.mp3", "tta: filename")
	eq(p["audio_preview_url"], p["download_urls"][0]["url"], "tta: audio preview")
	eq(p["tags"], ["music", "fantasy", "priest", "army"], "tta: merged tags")
	eq(p["content_types"], ["music", "sound"], "tta: content type map")
	eq(pk[1]["content_types"], ["sound"], "tta: ambience only")
	eq(pk[1]["thumbnail_url"], "https://images.tabletopaudio.com/df.jpg", "tta: thumbnail alternative")
	eq(p["license"]["spdx"], "CC-BY-NC-ND-4.0", "tta: license")
	check(str(p["license"]["attribution_text"]).contains("Battle Cleric"), "tta: attribution template rendered")
	eq(MarketPkg.license_class(p), "cc-nc", "tta: license class")
	check(MarketPkg.is_free(p), "tta: free")
	check(not res["has_more"], "tta: no paging")
	var prov := MarketPkg.provenance(p, "u")
	check(prov["license"] == "CC BY-NC-ND 4.0" and prov["package_id"] == p["id"] and str(prov["attribution"]).contains("Tabletop Audio"), "tta: provenance")


const WOO := """[{"id":101,"name":"Forest Road &#8211; Battlemap","permalink":"https://shop.example/product/forest-road/",
"short_description":"<p>A quiet <em>road</em>.</p>","description":"<p>long</p>",
"prices":{"price":"499","currency_code":"USD","currency_minor_unit":2},
"images":[{"src":"https://shop.example/a.jpg","thumbnail":"https://shop.example/a-300.jpg"},{"src":"https://shop.example/b.jpg","thumbnail":"https://shop.example/b-300.jpg"}],
"categories":[{"name":"Maps"}],"tags":[{"name":"Forest"},{"name":"Road"}]},
{"id":102,"name":"Free Tokens","permalink":"https://shop.example/product/free-tokens/","short_description":"","description":"<p>Thirty tokens</p>",
"prices":{"price":"0","currency_code":"USD","currency_minor_unit":2},"images":[],"categories":[],"tags":[]}]"""

func test_json_map_woocommerce() -> void:
	var preset: Dictionary = {}
	for pr: Array in MarketSources.presets():
		if str(pr[0]).begins_with("WooCommerce"):
			preset = pr[1]
	check(not preset.is_empty(), "woo: preset exists")
	var d := preset.duplicate(true)
	d["id"] = "shop"
	d["name"] = "Shop"
	d["type"] = "json_map"
	d["url"] = "https://shop.example/wp-json/wc/store/v1/products?per_page={per_page}&page={page}&search={query}"
	d["paging"]["per_page"] = 2
	var src := MarketSources.normalize(d)
	var res := MarketAdapters.parse(src, WOO)
	var pk: Array = res["packages"]
	eq(pk.size(), 2, "woo: count")
	if pk.size() < 2:
		return
	var p: Dictionary = pk[0]
	eq(p["title"], "Forest Road – Battlemap", "woo: numeric entity in title")
	eq(p["description"], "A quiet road.", "woo: short description html stripped")
	eq(p["price"], {"amount": 4.99, "currency": "USD"}, "woo: price in minor units")
	eq(MarketPkg.price_text(p), "4.99 USD", "woo: price text")
	eq(p["thumbnail_url"], "https://shop.example/a-300.jpg", "woo: thumbnail")
	eq(p["preview_urls"], ["https://shop.example/a.jpg", "https://shop.example/b.jpg"], "woo: previews wildcard")
	eq(p["tags"], ["Maps", "Forest", "Road"], "woo: categories + tags")
	eq(p["page_url"], "https://shop.example/product/forest-road/", "woo: permalink")
	check(p["requires_login"] and MarketPkg.direct_downloads(p).is_empty(), "woo: downloads only in browser")
	check((p["content_types"] as Array).has("map"), "woo: guessed map type")
	eq(pk[1]["description"], "Thirty tokens", "woo: description alternative")
	check(MarketPkg.is_free(pk[1]), "woo: free product")
	check(res["has_more"], "woo: has_more on full page")
	var req := MarketAdapters.request_for(src, "dark forest", 2)
	eq(req["url"], "https://shop.example/wp-json/wc/store/v1/products?per_page=2&page=2&search=dark%20forest", "woo: request template")
	check(MarketAdapters.capabilities(src)["search"] and MarketAdapters.capabilities(src)["paging"], "woo: capabilities")


const WIKI := """{"batchcomplete":"","continue":{"gsroffset":30},"query":{"pages":{
"222":{"pageid":222,"ns":6,"title":"File:Second.png","index":2,"imageinfo":[{"size":2000,"thumburl":"https://upload.example/thumb/second.png","url":"https://upload.example/second.png","descriptionurl":"https://commons.wikimedia.org/wiki/File:Second.png","extmetadata":{"LicenseShortName":{"value":"CC BY-SA 4.0"},"LicenseUrl":{"value":"https://creativecommons.org/licenses/by-sa/4.0"},"Artist":{"value":"<a href=\\"//x\\">Bob</a>"},"ImageDescription":{"value":"Second <b>map</b>"}}}]},
"111":{"pageid":111,"ns":6,"title":"File:First map.jpg","index":1,"imageinfo":[{"size":1000,"width":4000,"height":3000,"mime":"image/jpeg","thumburl":"https://upload.example/thumb/first.jpg","url":"https://upload.example/first.jpg?utm_source=x","descriptionurl":"https://commons.wikimedia.org/wiki/File:First_map.jpg","extmetadata":{"LicenseShortName":{"value":"Public domain"},"Artist":{"value":"Alice"}}}]}}}}"""

func test_json_map_wikimedia() -> void:
	var src := _default("wikimedia-commons")
	var pk: Array = MarketAdapters.parse(src, WIKI)["packages"]
	eq(pk.size(), 2, "wikimedia: count")
	if pk.size() < 2:
		return
	eq(pk[0]["title"], "First map.jpg", "wikimedia: sorted by index + prefix stripped")
	eq(pk[0]["download_urls"][0]["filename"], "first.jpg", "wikimedia: filename without query")
	eq(pk[0]["download_urls"][0]["size"], 1000, "wikimedia: size")
	eq(pk[0]["license"]["spdx"], "CC0-1.0", "wikimedia: public domain")
	eq(pk[1]["author"], "Bob", "wikimedia: artist html stripped")
	eq(pk[1]["license"]["name"], "CC BY-SA 4.0", "wikimedia: license name")
	eq(pk[1]["license"]["spdx"], "CC-BY-SA-4.0", "wikimedia: spdx guess")
	eq(MarketPkg.license_class(pk[1]), "cc", "wikimedia: license class")
	# wave 5: the file is listed by name with pixel size (only when the API returned it) and MIME type
	eq((pk[0]["download_urls"] as Array).size(), 1, "wikimedia: one file per result (no duplicate from `files`)")
	eq([MarketPkg.file_name(pk[0]["download_urls"][0]), pk[0]["download_urls"][0]["description"], pk[0]["download_urls"][0]["mime"]],
		["Original file", "4000 × 3000 px", "image/jpeg"], "wikimedia: named file with size description")
	eq(pk[1]["download_urls"][0]["description"], "", "wikimedia: no half-filled size description")
	eq([MarketPath.render_complete("{a} × {b} px", {"a": 3, "b": 4}), MarketPath.render_complete("{a} × {b} px", {"a": 3})], ["3 × 4 px", ""], "path: render_complete")
	var req := MarketAdapters.request_for(src, "", 2)
	check(str(req["url"]).contains("gsroffset=30") and str(req["url"]).contains("gsrsearch=fantasy%20map%20filetype%3Abitmap"), "wikimedia: offset paging + default query (%s)" % req["url"])
	var e := MarketAdapters.parse(src, "{\"error\":{\"code\":\"x\",\"info\":\"Bad request\"}}")
	check(str(e["error"]).contains("Bad request"), "json_map: api error surfaced")
	check(not str(MarketAdapters.parse(src, "<html>")["error"]).is_empty(), "json_map: invalid json")


const GH := """[{"id":1,"tag_name":"v1.2.0","name":"Autumn update","draft":false,"prerelease":false,"html_url":"https://github.com/o/packs/releases/tag/v1.2.0",
"published_at":"2026-10-01T12:00:00Z","body":"## Changes\\n* more maps","author":{"login":"octo"},"zipball_url":"https://api.github.com/repos/o/packs/zipball/v1.2.0",
"assets":[{"name":"packs-1.2.0.zip","size":1234,"content_type":"application/zip","browser_download_url":"https://github.com/o/packs/releases/download/v1.2.0/packs-1.2.0.zip","digest":"sha256:ABCDEF0123"},
{"name":"readme.txt","size":10,"content_type":"text/plain","browser_download_url":"https://github.com/o/packs/releases/download/v1.2.0/readme.txt","digest":null}]},
{"id":2,"tag_name":"v1.1.0","name":null,"draft":false,"prerelease":true,"html_url":"https://github.com/o/packs/releases/tag/v1.1.0","published_at":"2026-09-01T12:00:00Z","body":null,"author":null,"zipball_url":"https://api.github.com/repos/o/packs/zipball/v1.1.0","assets":[]},
{"id":3,"tag_name":"v9","draft":true,"assets":[]}]"""

func test_github_releases() -> void:
	var src := MarketSources.normalize({"id": "gh", "name": "GH", "type": "github_releases", "url": "https://github.com/o/packs/"})
	eq(MarketAdapters.github_repo("o/packs"), "o/packs", "github repo short")
	eq(MarketAdapters.github_repo("https://github.com/o/packs.git"), "o/packs", "github repo url")
	eq(MarketAdapters.github_repo("https://example.org/o/packs"), "", "github repo foreign url")
	var req := MarketAdapters.request_for(src, "", 2, "", "tok")
	eq(req["url"], "https://api.github.com/repos/o/packs/releases?per_page=20&page=2", "github: api url")
	check((req["headers"] as Array).has("Authorization: Bearer tok"), "github: optional token header")
	var pk: Array = MarketAdapters.parse(src, GH)["packages"]
	eq(pk.size(), 2, "github: drafts skipped")
	if pk.size() < 2:
		return
	var p: Dictionary = pk[0]
	eq(p["id"], "gh:v1.2.0", "github: id")
	eq(p["title"], "packs Autumn update", "github: title with repo name")
	eq(p["version"], "v1.2.0", "github: version")
	eq(p["author"], "octo", "github: author")
	eq((p["download_urls"] as Array).size(), 2, "github: assets")
	eq(p["download_urls"][0]["sha256"], "abcdef0123", "github: digest -> sha256")
	eq(p["download_urls"][0]["size"], 1234, "github: asset size")
	eq(p["size"], 1244, "github: total size")
	eq(pk[1]["title"], "packs v1.1.0", "github: tag as name")
	eq(pk[1]["download_urls"][0]["filename"], "packs-v1.1.0.zip", "github: zipball fallback")
	check((pk[1]["tags"] as Array).has("Pre-release"), "github: prerelease tag")
	check(str(MarketAdapters.parse(src, "{\"message\":\"API rate limit exceeded\"}")["error"]).contains("rate limit"), "github: error message")


func test_dmc_index() -> void:
	var path := ProjectSettings.globalize_path("res://market/examples/dmc_index.example.json")
	var text := FileAccess.get_file_as_string(path)
	check(not text.is_empty(), "dmc_index: example file exists")
	var src := MarketSources.normalize({"id": "idx", "name": "Index", "type": "dmc_index", "url": "https://example.org/dmc/index.json"})
	var res := MarketAdapters.parse(src, text, {"url": "https://example.org/dmc/index.json"})
	eq(res["error"], "", "dmc_index: no error")
	var pk: Array = res["packages"]
	eq(pk.size(), 3, "dmc_index: count")
	if pk.size() < 3:
		return
	var p: Dictionary = pk[0]
	eq(p["id"], "idx:forest-roads", "dmc_index: id")
	eq(p["thumbnail_url"], "https://example.org/dmc/thumbs/forest-roads.webp", "dmc_index: relative thumbnail")
	eq(p["download_urls"][0]["url"], "https://example.org/dmc/files/forest-roads-1.2.0.zip", "dmc_index: relative download")
	eq(p["download_urls"][0]["sha256"], "9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08", "dmc_index: sha256")
	eq(p["download_urls"][0]["mime"], "application/zip", "dmc_index: format -> mime")
	eq(p["size"], 48211457 + 9400000 + 9100000 + 7300000 + 820000, "dmc_index: size of all files")
	eq((p["download_urls"] as Array).size(), 5, "dmc_index: several files")
	eq([p["download_urls"][0]["label"], p["download_urls"][1]["name"], p["download_urls"][1]["description"]], ["Komplettpaket", "Tag", "30x40 Felder, 140 ppi, mit Raster"], "dmc_index: file names + description")
	eq([p["download_urls"][0]["type"], p["download_urls"][2]["type"], p["download_urls"][3]["type"], p["download_urls"][4]["type"]], ["archive", "image", "image", "document"], "dmc_index: file types")
	eq(p["detail_url"], "https://example.org/dmc/packages/forest-roads.json", "dmc_index: manifest")
	eq(p["license"]["spdx"], "CC-BY-4.0", "dmc_index: license")
	check(str(p["license"]["attribution_text"]).contains("Mara Beispiel"), "dmc_index: attribution")
	eq(p["content_types"], ["map", "pack"], "dmc_index: content types")
	eq((p["preview_urls"] as Array).size(), 2, "dmc_index: previews")
	check(MarketPkg.is_free(p), "dmc_index: free without price")
	eq(pk[1]["license"]["spdx"], "CC0-1.0", "dmc_index: spdx only license")
	eq(pk[1]["download_urls"][1]["label"], "Ruhiger Abend", "dmc_index: download label")
	eq(MarketPkg.price_text(pk[2]), "4.99 EUR", "dmc_index: price")
	check(MarketPkg.direct_downloads(pk[2]).is_empty(), "dmc_index: requires_login download is not direct")
	check(res["has_more"] and res["next"] == "https://example.org/dmc/page2.json", "dmc_index: next page")
	eq(MarketAdapters.request_for(src, "", 2, str(res["next"]))["url"], "https://example.org/dmc/page2.json", "dmc_index: cursor request")
	check(not str(MarketAdapters.parse(src, "{\"dmc_index\":2,\"packages\":[]}")["error"]).is_empty(), "dmc_index: newer version rejected")
	check(not str(MarketAdapters.parse(src, "{\"foo\":1}")["error"]).is_empty(), "dmc_index: missing packages")


const OGA := """<html><head><title>Fallback &amp; Title</title>
<meta property="og:title" content="Dungeon Crawl 32x32 tiles" /><meta property="og:image" content="/sites/default/files/tiles.png"/>
<meta name="description" content="Over 3000 tiles &amp; more"><meta property="og:site_name" content="OpenGameArt.org">
</head><body><span class='username' property='foaf:name'>bart</span>
<div class='license-name'>CC0</div>
<a href="https://opengameart.org/sites/default/files/crawl-tiles%20Oct-5-2010.zip" type="application/zip; length=2703511">crawl-tiles</a>
<a href="/sites/default/files/extra.ogg">ogg</a><a href="/about.html">about</a>
<a href="/sites/default/files/extra.ogg">dupe</a><img src="x.png"></body></html>"""

func test_opengraph_manual_robots() -> void:
	var src := MarketSources.normalize({"id": "oga", "name": "OGA", "type": "html_opengraph", "free": true, "urls": ["https://opengameart.org/content/dungeon-crawl-32x32-tiles"]})
	var res := MarketAdapters.parse(src, OGA, {"url": "https://opengameart.org/content/dungeon-crawl-32x32-tiles"})
	var pk: Array = res["packages"]
	eq(pk.size(), 1, "og: one card per page")
	if pk.size() == 1:
		var p: Dictionary = pk[0]
		eq(p["title"], "Dungeon Crawl 32x32 tiles", "og: title")
		eq(p["thumbnail_url"], "https://opengameart.org/sites/default/files/tiles.png", "og: absolute image")
		eq(p["description"], "Over 3000 tiles & more", "og: description fallback")
		eq(p["author"], "bart", "og: author markup")
		eq(p["license"]["spdx"], "CC0-1.0", "og: license-name")
		eq((p["download_urls"] as Array).size(), 2, "og: archive + audio links, no duplicates")
		eq(p["download_urls"][0]["filename"], "crawl-tiles Oct-5-2010.zip", "og: decoded filename")
		eq(p["download_urls"][0]["size"], 2703511, "og: length from type attribute")
		eq(p["download_urls"][1]["url"], "https://opengameart.org/sites/default/files/extra.ogg", "og: relative link")
		check(MarketPkg.is_free(p), "og: free flag of the source")
		eq(p["page_url"], "https://opengameart.org/content/dungeon-crawl-32x32-tiles", "og: page url")
	var none := MarketAdapters.parse(src, "<html><body>no meta</body></html>", {"url": "https://x.org/a"})
	check(not str(none["error"]).is_empty(), "og: page without metadata reports an error")
	var t := MarketAdapters.parse(src, "<html><head><title>Only Title</title></head></html>", {"url": "https://x.org/a"})
	eq((t["packages"] as Array).size(), 1, "og: <title> fallback")
	# manual bookmark
	var bm := _default("forgotten-adventures")
	var b: Array = MarketAdapters.parse(bm, "")["packages"]
	check(b.size() == 1 and b[0]["requires_login"] and (b[0]["download_urls"] as Array).is_empty() and b[0]["page_url"] == "https://www.forgotten-adventures.net/", "manual: bookmark card")
	var gi: Array = MarketAdapters.parse(_default("game-icons"), "")["packages"]
	check(gi.size() == 1 and MarketPkg.direct_downloads(gi[0]).size() == 2 and gi[0]["license"]["spdx"] == "CC-BY-3.0" and MarketPkg.is_free(gi[0]), "manual: game-icons direct archive")
	# robots.txt
	var robots := "User-agent: *\nDisallow: /search\nDisallow: /game/download/\nAllow: /search/help\n\nUser-agent: BadBot\nDisallow: /\n# comment\nUser-agent: GPTBot\nUser-agent: tableimp-test\nDisallow: /private*.html$\n"
	check(MarketAdapters.robots_allows(robots, "/game-assets/free", "TableImp"), "robots: allowed path")
	check(not MarketAdapters.robots_allows(robots, "/search?q=x", "TableImp"), "robots: disallowed prefix")
	check(MarketAdapters.robots_allows(robots, "/search/help", "TableImp"), "robots: longer allow wins")
	check(not MarketAdapters.robots_allows(robots, "/anything", "BadBot/1.0"), "robots: specific group")
	check(MarketAdapters.robots_allows(robots, "/search", "tableimp-test"), "robots: specific group replaces *")
	check(not MarketAdapters.robots_allows(robots, "/private/a.html", "tableimp-test"), "robots: wildcard + anchor")
	check(MarketAdapters.robots_allows(robots, "/private/a.html?x", "tableimp-test"), "robots: anchor mismatch")
	check(MarketAdapters.robots_allows("", "/x", "TableImp"), "robots: empty file")


func test_requests() -> void:
	var fs := _default("freesound")
	check(not str(MarketAdapters.request_for(fs, "rain")["error"]).is_empty(), "needs_key: error without key")
	var req := MarketAdapters.request_for(fs, "heavy rain", 2, "", "SECRET")
	check(str(req["url"]).contains("query=heavy%20rain") and str(req["url"]).contains("page=2") and str(req["url"]).contains("token=SECRET"), "freesound: request")
	eq(MarketListing._redact(str(req["url"])).contains("SECRET"), false, "listing: api key never cached")
	var px := MarketAdapters.request_for(_default("pixabay"), "", 1, "", "K")
	check(str(px["url"]).contains("key=K") and str(px["url"]).contains("q=fantasy%20landscape"), "pixabay: default query")
	var hdr := MarketSources.normalize({"id": "h", "type": "json_map", "url": "https://api.x/items", "needs_key": true, "key_header": "Authorization: Token {key}"})
	check((MarketAdapters.request_for(hdr, "", 1, "", "abc")["headers"] as Array).has("Authorization: Token abc"), "json_map: key header")
	for d in MarketSources.defaults():
		var caps := MarketAdapters.capabilities(d)
		check(caps.has("search") and caps.has("paging") and caps.has("direct_download") and caps.has("needs_key"), "capabilities shape for " + str(d["id"]))
	eq(MarketAdapters.ttl(_default("itch-battlemaps")), 3600, "ttl rss")
	eq(MarketAdapters.ttl(_default("tabletop-audio")), 21600, "ttl index")


func test_pkg_helpers() -> void:
	eq(MarketPkg.guess_spdx("CC BY-NC-SA 4.0"), "CC-BY-NC-SA-4.0", "spdx guess nc-sa")
	eq(MarketPkg.guess_spdx("Creative Commons Attribution 3.0"), "CC-BY-3.0", "spdx guess long name")
	eq(MarketPkg.guess_spdx("Public Domain"), "CC0-1.0", "spdx guess pd")
	eq(MarketPkg.guess_spdx("MIT License"), "MIT", "spdx mit")
	eq(MarketPkg.guess_spdx("Proprietary"), "", "spdx unknown")
	eq(MarketAdapters.license_name_from_url("https://creativecommons.org/licenses/by-nc/4.0/"), "CC BY-NC 4.0", "license from cc url")
	eq(MarketAdapters.license_name_from_url("http://creativecommons.org/publicdomain/zero/1.0/"), "CC0", "license from cc0 url")
	var p := MarketPkg.make("s", "1")
	p["title"] = "Dark Forest Battlemap"
	p["tags"] = ["night"]
	check(MarketPkg.matches(p, "forest NIGHT") and not MarketPkg.matches(p, "forest desert"), "matches all words")
	eq(MarketPkg.license_badge({"license": {"spdx": "CC-BY-NC-ND-4.0"}}), "CC BY-NC-ND", "license badge")
	eq(MarketPkg.price_text(p), "", "unknown price")
	eq(MarketPkg.strip_html("<p>A<br>B &amp; C</p><p>D</p>"), "A\nB & C\nD", "strip html")
	eq(MarketPkg.decode_entities("&#8211;&#x41;&unknown;"), "–A&unknown;", "numeric entities")
	check(str(MarketPkg.attribution_text(p)).contains("Dark Forest Battlemap"), "default attribution text")

# ================================================================ fake transport

class FakeServer:
	extends RefCounted
	var routes: Dictionary = {}       # url -> Callable(req: Dictionary) -> response Dictionary
	var log: Array = []               # [{url, headers: PackedStringArray, range: int, if_range: String}]
	var chunk := 1000

	func hits(url: String) -> int:
		var n := 0
		for r: Dictionary in log:
			if r["url"] == url:
				n += 1
		return n

	func handle(url: String, headers: PackedStringArray) -> Dictionary:
		var req := {"url": url, "headers": headers, "range": 0, "if_range": "", "n": hits(url) + 1}
		for h in headers:
			if h.begins_with("Range: bytes="):
				req["range"] = h.trim_prefix("Range: bytes=").trim_suffix("-").to_int()
			elif h.begins_with("If-Range: "):
				req["if_range"] = h.trim_prefix("If-Range: ")
		log.append(req)
		if not routes.has(url):
			return {"ok": true, "code": 404, "headers": {}, "body": PackedByteArray()}
		return (routes[url] as Callable).call(req)


class FakeTransport:
	extends RefCounted
	var server: FakeServer
	var _body: PackedByteArray
	var _pos := 0
	var _cut := -1
	var closed := false

	func _init(s: FakeServer) -> void:
		server = s

	func request(url: String, headers: PackedStringArray) -> Dictionary:
		var r := server.handle(url, headers)
		if not bool(r.get("ok", true)):
			return {"ok": false, "error": str(r.get("error", "Netzwerkfehler")), "code": 0, "headers": {}}
		_body = r.get("body", PackedByteArray())
		_cut = int(r.get("cut", -1))
		return {"ok": true, "error": "", "code": int(r["code"]), "headers": r.get("headers", {})}

	func read() -> Dictionary:
		if _cut >= 0 and _pos >= _cut:
			return {"data": PackedByteArray(), "done": true, "error": "Verbindung unterbrochen"}
		var limit := _body.size() if _cut < 0 else mini(_cut, _body.size())
		var n := mini(server.chunk, limit - _pos)
		var data := _body.slice(_pos, _pos + n)
		_pos += n
		return {"data": data, "done": _cut < 0 and _pos >= _body.size(), "error": ""}

	func close() -> void:
		closed = true


static func make_data(n: int, seed_value: int = 7) -> PackedByteArray:
	var b := PackedByteArray()
	b.resize(n)
	var x := seed_value
	for i in n:
		x = (x * 1103515245 + 12345) & 0x7fffffff
		b[i] = (x >> 16) & 0xff
	return b


static func sha(data: PackedByteArray) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(data)
	return ctx.finish().hex_encode()


## Route serving `data` with Range support. opts: etag, ignore_range, cut_first (bytes delivered
## by the first request before the connection drops), no_length
static func file_route(data: PackedByteArray, opts: Dictionary = {}) -> Callable:
	return func(req: Dictionary) -> Dictionary:
		var etag := str(opts.get("etag", "\"v1\""))
		var headers := {"etag": etag}
		var start := int(req["range"])
		var cut := int(opts.get("cut_first", -1)) if int(req["n"]) == 1 else -1
		if start > 0 and not bool(opts.get("ignore_range", false)) and (str(req["if_range"]).is_empty() or req["if_range"] == etag):
			if start >= data.size():
				return {"code": 416, "headers": {"content-range": "bytes */%d" % data.size()}, "body": PackedByteArray()}
			headers["content-range"] = "bytes %d-%d/%d" % [start, data.size() - 1, data.size()]
			headers["content-length"] = str(data.size() - start)
			return {"code": 206, "headers": headers, "body": data.slice(start), "cut": cut}
		if not bool(opts.get("no_length", false)):
			headers["content-length"] = str(data.size())
		return {"code": 200, "headers": headers, "body": data, "cut": cut}


func _env(server: FakeServer, extra: Dictionary = {}) -> Dictionary:
	var slept: Array = []
	var env := {
		"make_transport": func() -> Variant: return FakeTransport.new(server),
		"sleep": func(ms: int) -> void: slept.append(ms),
		"backoff_base_ms": 100, "_slept": slept,
	}
	for k in extra:
		env[k] = extra[k]
	return env


func _dest(name: String) -> String:
	var p := _tmp.path_join(name)
	for f in [p, MarketDlEngine.part_path(p), MarketDlEngine.sidecar_path(p)]:
		if FileAccess.file_exists(f):
			DirAccess.remove_absolute(f)
	return p

# ================================================================ download state machine

func test_engine_basic_and_resume() -> void:
	var data := make_data(5300)
	var url := "https://files.example/pack.zip"
	# plain download
	var server := FakeServer.new()
	server.routes[url] = file_route(data)
	var dest := _dest("basic.zip")
	var progress: Array = []
	var r := MarketDlEngine.run({"url": url, "dest": dest}, _env(server, {"progress": func(b: int, t: int) -> void: progress.append([b, t])}))
	eq(r["state"], "done", "engine: basic download (%s)" % r["error"])
	eq(FileAccess.get_file_as_bytes(dest), data, "engine: file content")
	eq(r["sha256"], sha(data), "engine: streaming sha256")
	eq([r["bytes"], r["total"], r["attempts"]], [5300, 5300, 1], "engine: bytes / total / attempts")
	check(not FileAccess.file_exists(MarketDlEngine.part_path(dest)) and not FileAccess.file_exists(MarketDlEngine.sidecar_path(dest)), "engine: part + sidecar removed")
	check(progress.size() >= 6 and progress[progress.size() - 1] == [5300, 5300], "engine: progress callbacks")
	check(", ".join(server.log[0]["headers"]).contains("User-Agent: TableImp/") and not ", ".join(server.log[0]["headers"]).contains("Range"), "engine: first request without Range")

	# connection drops after 2000 bytes -> retry resumes with Range + If-Range -> 206
	server = FakeServer.new()
	server.routes[url] = file_route(data, {"cut_first": 2000, "etag": "\"abc\""})
	dest = _dest("resume.zip")
	var env := _env(server)
	r = MarketDlEngine.run({"url": url, "dest": dest}, env)
	eq(r["state"], "done", "engine: resume after drop (%s)" % r["error"])
	eq(r["attempts"], 2, "engine: resume attempts")
	eq([server.log[1]["range"], server.log[1]["if_range"]], [2000, "\"abc\""], "engine: Range + If-Range sent")
	eq(r["resumed_from"], 2000, "engine: resumed_from")
	check(not r["restarted"], "engine: 206 does not restart")
	eq(FileAccess.get_file_as_bytes(dest), data, "engine: resumed file content")
	eq(r["waited_ms"], 100, "engine: one backoff wait")
	var slept_total := 0
	for ms: int in env["_slept"]:
		slept_total += ms
	eq(slept_total, 100, "engine: sleep through env")

	# server answers 200 instead of 206 -> restart from zero, no duplicated prefix
	server = FakeServer.new()
	server.routes[url] = file_route(data, {"cut_first": 3000, "ignore_range": true})
	dest = _dest("restart.zip")
	r = MarketDlEngine.run({"url": url, "dest": dest}, _env(server))
	eq(r["state"], "done", "engine: 200 instead of 206 (%s)" % r["error"])
	check(r["restarted"], "engine: restarted flag")
	eq(FileAccess.get_file_as_bytes(dest), data, "engine: restarted file content is not corrupted")

	# file changed on the server (If-Range mismatch) -> 200 with the new content
	var data2 := make_data(4100, 99)
	server = FakeServer.new()
	server.routes[url] = file_route(data, {"cut_first": 1000, "etag": "\"old\""})
	dest = _dest("changed.zip")
	var flag := {"stop": ""}
	var stop_cb := func() -> String: return flag["stop"]
	var prog_cb := func(b: int, _t: int) -> void:
		if b >= 1000:
			flag["stop"] = "pause"
	r = MarketDlEngine.run({"url": url, "dest": dest}, _env(server, {"stop": stop_cb, "progress": prog_cb}))
	eq(r["state"], "paused", "engine: paused mid-way")
	server.routes[url] = file_route(data2, {"etag": "\"new\""})
	r = MarketDlEngine.run({"url": url, "dest": dest}, _env(server))
	eq(r["state"], "done", "engine: changed file (%s)" % r["error"])
	check(r["restarted"], "engine: If-Range mismatch restarts")
	eq(FileAccess.get_file_as_bytes(dest), data2, "engine: new content after change")

	# partial file already complete -> 416 with matching total counts as complete
	server = FakeServer.new()
	server.routes[url] = file_route(data)
	dest = _dest("complete.zip")
	Store.write_bytes(MarketDlEngine.part_path(dest), data)
	Store.write_json(MarketDlEngine.sidecar_path(dest), {"url": url, "etag": "\"v1\"", "last_modified": "", "total": -1})
	r = MarketDlEngine.run({"url": url, "dest": dest}, _env(server))
	eq(r["state"], "done", "engine: 416 on complete part (%s)" % r["error"])
	eq(FileAccess.get_file_as_bytes(dest), data, "engine: complete part kept")

	# unknown length (no Content-Length)
	server = FakeServer.new()
	server.routes[url] = file_route(data, {"no_length": true})
	dest = _dest("nolength.zip")
	r = MarketDlEngine.run({"url": url, "dest": dest}, _env(server))
	check(r["state"] == "done" and r["total"] == 5300, "engine: unknown length")

	# a stale part of ANOTHER url is discarded
	server = FakeServer.new()
	server.routes[url] = file_route(data)
	dest = _dest("stale.zip")
	Store.write_bytes(MarketDlEngine.part_path(dest), make_data(700, 3))
	Store.write_json(MarketDlEngine.sidecar_path(dest), {"url": "https://other.example/x", "etag": "", "last_modified": "", "total": 9})
	r = MarketDlEngine.run({"url": url, "dest": dest}, _env(server))
	check(r["state"] == "done" and server.log[0]["range"] == 0 and FileAccess.get_file_as_bytes(dest) == data, "engine: foreign part discarded")


func _part_size(dest: String) -> int:
	return MarketFolderWatch.file_size(MarketDlEngine.part_path(dest))


func test_engine_redirects() -> void:
	var data := make_data(2500)
	var server := FakeServer.new()
	var a := "https://github.example/o/r/releases/download/v1/pack.zip"
	var b := "https://github.example/files/pack.zip"
	var c := "https://cdn.example/obj/123?sig=abc"
	server.routes[a] = func(_r: Dictionary) -> Dictionary: return {"code": 302, "headers": {"location": "/files/pack.zip"}, "body": PackedByteArray()}
	server.routes[b] = func(_r: Dictionary) -> Dictionary: return {"code": 301, "headers": {"location": c}, "body": PackedByteArray()}
	server.routes[c] = file_route(data)
	var dest := _dest("redirect.zip")
	var r := MarketDlEngine.run({"url": a, "dest": dest, "headers": ["X-Api-Key: secret"]}, _env(server))
	eq(r["state"], "done", "redirect: followed (%s)" % r["error"])
	eq(r["redirects"], 2, "redirect: count")
	eq(r["final_url"], c, "redirect: final url")
	eq([server.log[0]["url"], server.log[1]["url"], server.log[2]["url"]], [a, b, c], "redirect: relative + absolute Location")
	check(", ".join(server.log[1]["headers"]).contains("X-Api-Key") and not ", ".join(server.log[2]["headers"]).contains("X-Api-Key"), "redirect: custom headers are not sent to another host")
	eq(FileAccess.get_file_as_bytes(dest), data, "redirect: content")

	# https -> http downgrade is refused
	server = FakeServer.new()
	server.routes[a] = func(_r: Dictionary) -> Dictionary: return {"code": 302, "headers": {"location": "http://plain.example/pack.zip"}, "body": PackedByteArray()}
	r = MarketDlEngine.run({"url": a, "dest": _dest("downgrade.zip")}, _env(server))
	check(r["state"] == "failed" and str(r["error"]).contains("Insecure redirect") and server.log.size() == 1, "redirect: https -> http refused")

	# redirect loop
	server = FakeServer.new()
	server.routes[a] = func(_r: Dictionary) -> Dictionary: return {"code": 302, "headers": {"location": a}, "body": PackedByteArray()}
	r = MarketDlEngine.run({"url": a, "dest": _dest("loop.zip")}, _env(server))
	check(r["state"] == "failed" and str(r["error"]).contains("Too many redirects"), "redirect: loop detected")

	# redirect without Location
	server = FakeServer.new()
	server.routes[a] = func(_r: Dictionary) -> Dictionary: return {"code": 302, "headers": {}, "body": PackedByteArray()}
	r = MarketDlEngine.run({"url": a, "dest": _dest("noloc.zip")}, _env(server))
	eq(r["state"], "failed", "redirect: missing Location")

	# Content-Disposition file name is reported
	server = FakeServer.new()
	server.routes[a] = func(_r: Dictionary) -> Dictionary:
		return {"code": 200, "headers": {"content-length": "2500", "content-disposition": "attachment; filename=\"Real Name.zip\""}, "body": data}
	r = MarketDlEngine.run({"url": a, "dest": _dest("named.zip")}, _env(server))
	eq(r["suggested_filename"], "Real Name.zip", "engine: suggested filename")


func test_engine_checksum_retry() -> void:
	var data := make_data(3200)
	var url := "https://files.example/sum.zip"
	var server := FakeServer.new()
	server.routes[url] = file_route(data)
	var dest := _dest("sum_ok.zip")
	var phases: Array = []
	var r := MarketDlEngine.run({"url": url, "dest": dest, "sha256": "SHA256:" + sha(data).to_upper()}, _env(server, {"phase": func(n: String, _i: String) -> void: phases.append(n)}))
	eq(r["state"], "done", "checksum: match (prefix + case tolerated)")
	check(phases.has("downloading") and phases.has("verifying"), "checksum: phases reported")
	dest = _dest("sum_bad.zip")
	r = MarketDlEngine.run({"url": url, "dest": dest, "sha256": sha(make_data(10))}, _env(server))
	check(r["state"] == "failed" and str(r["error"]).contains("Checksum mismatch"), "checksum: mismatch fails")
	check(not FileAccess.file_exists(dest) and not FileAccess.file_exists(MarketDlEngine.part_path(dest)) and r["bytes"] == 0, "checksum: corrupt file removed")

	# 503, then 429 with Retry-After, then success
	server = FakeServer.new()
	var ok := file_route(data)
	server.routes[url] = func(req: Dictionary) -> Dictionary:
		if int(req["n"]) == 1:
			return {"code": 503, "headers": {}, "body": PackedByteArray()}
		if int(req["n"]) == 2:
			return {"code": 429, "headers": {"retry-after": "3"}, "body": PackedByteArray()}
		return ok.call(req)
	phases.clear()
	var infos: Array = []
	var phase_cb := func(n: String, i: String) -> void:
		phases.append(n)
		infos.append(i)
	var env := _env(server, {"phase": phase_cb})
	r = MarketDlEngine.run({"url": url, "dest": _dest("retry.zip")}, env)
	eq(r["state"], "done", "retry: succeeds on third attempt (%s)" % r["error"])
	eq(r["attempts"], 3, "retry: attempts")
	eq(r["waited_ms"], 100 + 3000, "retry: backoff then Retry-After")
	check(phases.has("waiting") and ", ".join(infos).contains("retrying in"), "retry: waiting phase with hint")

	# permanent server error: exponential backoff, gives up after max_attempts
	server = FakeServer.new()
	server.routes[url] = func(_r: Dictionary) -> Dictionary: return {"code": 500, "headers": {}, "body": PackedByteArray()}
	r = MarketDlEngine.run({"url": url, "dest": _dest("fail.zip")}, _env(server, {"max_attempts": 4}))
	check(r["state"] == "failed" and str(r["error"]).contains("500"), "retry: gives up")
	eq(server.log.size(), 4, "retry: max attempts respected")
	eq(r["waited_ms"], 100 + 200 + 400, "retry: exponential backoff")

	# Retry-After beyond the limit -> fail instead of sleeping for hours
	server = FakeServer.new()
	server.routes[url] = func(_r: Dictionary) -> Dictionary: return {"code": 503, "headers": {"retry-after": "86400"}, "body": PackedByteArray()}
	r = MarketDlEngine.run({"url": url, "dest": _dest("longwait.zip")}, _env(server))
	check(r["state"] == "failed" and server.log.size() == 1, "retry: absurd Retry-After fails fast")

	# 404 / 403 are fatal (no retry)
	server = FakeServer.new()
	r = MarketDlEngine.run({"url": url, "dest": _dest("404.zip")}, _env(server))
	check(r["state"] == "failed" and server.log.size() == 1 and str(r["error"]).contains("404"), "fatal: 404")
	server.routes[url] = func(_r: Dictionary) -> Dictionary: return {"code": 403, "headers": {}, "body": PackedByteArray()}
	r = MarketDlEngine.run({"url": url, "dest": _dest("403.zip")}, _env(server))
	check(r["state"] == "failed" and str(r["error"]).contains("sign-in"), "fatal: 403 hints at login")

	# network errors (connect failure) are retried
	server = FakeServer.new()
	server.routes[url] = func(req: Dictionary) -> Dictionary:
		if int(req["n"]) < 3:
			return {"ok": false, "error": "Server nicht erreichbar"}
		return ok.call(req)
	r = MarketDlEngine.run({"url": url, "dest": _dest("net.zip")}, _env(server))
	check(r["state"] == "done" and r["attempts"] == 3, "retry: connection errors")
	check(MarketDlEngine.run({"url": "notaurl", "dest": _dest("x")}, _env(server))["state"] == "failed", "engine: invalid url")


func test_engine_pause_cancel() -> void:
	var data := make_data(8000)
	var url := "https://files.example/big.zip"
	var server := FakeServer.new()
	server.routes[url] = file_route(data)
	var dest := _dest("pause.zip")
	var holder := {"stop": ""}
	var stop_cb := func() -> String: return holder["stop"]
	var pause_at := func(b: int, _t: int) -> void:
		if b >= 3000:
			holder["stop"] = "pause"
	var env := _env(server, {"stop": stop_cb, "progress": pause_at})
	var r := MarketDlEngine.run({"url": url, "dest": dest}, env)
	eq(r["state"], "paused", "pause: state")
	check(int(r["bytes"]) >= 3000 and int(r["bytes"]) < 8000, "pause: partial bytes (%d)" % r["bytes"])
	eq(_part_size(dest), int(r["bytes"]), "pause: .part keeps the data")
	check(FileAccess.file_exists(MarketDlEngine.sidecar_path(dest)) and not FileAccess.file_exists(dest), "pause: sidecar kept, no final file")
	var paused_at := int(r["bytes"])
	r = MarketDlEngine.run({"url": url, "dest": dest}, _env(server))
	eq(r["state"], "done", "resume after pause (%s)" % r["error"])
	eq(r["resumed_from"], paused_at, "resume: continues at the paused offset")
	eq(server.log[1]["range"], paused_at, "resume: Range header")
	eq(FileAccess.get_file_as_bytes(dest), data, "resume: content")

	# cancel removes the partial file
	dest = _dest("cancel.zip")
	holder["stop"] = ""
	var cancel_at := func(b: int, _t: int) -> void:
		if b >= 2000:
			holder["stop"] = "cancel"
	env = _env(server, {"stop": stop_cb, "progress": cancel_at})
	r = MarketDlEngine.run({"url": url, "dest": dest}, env)
	eq(r["state"], "canceled", "cancel: state")
	check(not FileAccess.file_exists(MarketDlEngine.part_path(dest)) and not FileAccess.file_exists(MarketDlEngine.sidecar_path(dest)) and r["bytes"] == 0, "cancel: partial file removed")

	# stop during backoff
	server = FakeServer.new()
	server.routes[url] = func(_r: Dictionary) -> Dictionary: return {"code": 503, "headers": {}, "body": PackedByteArray()}
	holder["stop"] = ""
	var sleep_cb := func(_ms: int) -> void: holder["stop"] = "pause"
	env = _env(server, {"stop": stop_cb, "backoff_base_ms": 5000, "sleep": sleep_cb})
	r = MarketDlEngine.run({"url": url, "dest": _dest("wait.zip")}, env)
	check(r["state"] == "paused" and server.log.size() == 1, "pause: interrupts the backoff wait")

# ================================================================ watched folder

func test_folder_watch() -> void:
	var w := MarketFolderWatch.new()
	var sizes := {"old.zip": 10, "new.zip": 100, "pic.png": 5}
	var size_of := func(n: String) -> int: return int(sizes.get(n, 0))
	w.begin(PackedStringArray(["old.zip"]))
	eq(w.update(PackedStringArray(["old.zip"]), size_of), PackedStringArray(), "watch: baseline files are ignored")
	# browser writes new.zip via a temp sibling
	eq(w.update(PackedStringArray(["old.zip", "new.zip.crdownload"]), size_of), PackedStringArray(), "watch: temp file only")
	eq(w.update(PackedStringArray(["old.zip", "new.zip", "new.zip.crdownload"]), size_of), PackedStringArray(), "watch: first sighting")
	sizes["new.zip"] = 200
	eq(w.update(PackedStringArray(["old.zip", "new.zip", "new.zip.crdownload"]), size_of), PackedStringArray(), "watch: size still changing")
	eq(w.update(PackedStringArray(["old.zip", "new.zip", "new.zip.crdownload"]), size_of), PackedStringArray(), "watch: stable once")
	eq(w.update(PackedStringArray(["old.zip", "new.zip", "new.zip.crdownload"]), size_of), PackedStringArray(), "watch: stable but temp sibling present")
	eq(w.update(PackedStringArray(["old.zip", "new.zip"]), size_of), PackedStringArray(["new.zip"]), "watch: ready when the temp sibling is gone")
	eq(w.update(PackedStringArray(["old.zip", "new.zip"]), size_of), PackedStringArray(), "watch: reported only once")
	# plain file without temp sibling needs STABLE_POLLS identical sizes
	var names := PackedStringArray(["old.zip", "new.zip", "pic.png", "notes.txt", ".hidden.zip"])
	eq(w.update(names, size_of), PackedStringArray(), "watch: png poll 1")
	eq(w.update(names, size_of), PackedStringArray(), "watch: png poll 2")
	eq(w.update(names, size_of), PackedStringArray(["pic.png"]), "watch: png ready, txt + hidden ignored")
	# zero-byte placeholder never becomes ready; Safari .download bundle blocks its target
	sizes["empty.zip"] = 0
	sizes["safari.zip"] = 50
	names = PackedStringArray(["empty.zip", "safari.zip", "safari.zip.download"])
	for i in 4:
		eq(w.update(names, size_of), PackedStringArray(), "watch: empty / safari poll %d" % i)
	names = PackedStringArray(["empty.zip", "safari.zip"])
	eq(w.update(names, size_of), PackedStringArray(["safari.zip"]), "watch: safari download finished")
	# a file that disappears and comes back starts over
	sizes["again.mp3"] = 9
	w.update(PackedStringArray(["again.mp3"]), size_of)
	w.update(PackedStringArray([]), size_of)
	eq(w.update(PackedStringArray(["again.mp3"]), size_of), PackedStringArray(), "watch: counter reset after disappearing")
	check(MarketFolderWatch.is_importable("a.dungeondraft_pack") and MarketFolderWatch.is_importable("A.PNG") and not MarketFolderWatch.is_importable("a.exe"), "watch: extensions")
	check(MarketFolderWatch.is_temp("x.zip.part") and MarketFolderWatch.is_temp("x.crdownload") and not MarketFolderWatch.is_temp("x.zip"), "watch: temp extensions")
	# first update() without begin() only records the baseline
	var w2 := MarketFolderWatch.new()
	eq(w2.update(PackedStringArray(["a.zip"]), size_of), PackedStringArray(), "watch: implicit baseline")
	check(w2.is_started(), "watch: started")
	# real directory listing
	var dir := _tmp.path_join("watch")
	Store.ensure_dir(dir)
	Store.write_text(dir.path_join("a.zip"), "data")
	Store.write_text(dir.path_join(".DS_Store"), "x")
	var listed := MarketFolderWatch.list_dir(dir)
	check(listed.has("a.zip") and not listed.has(".DS_Store"), "watch: list_dir hides dot files")
	eq(MarketFolderWatch.file_size(dir.path_join("a.zip")), 4, "watch: file_size")

# ================================================================ credits / sources

func test_credits() -> void:
	var md := MarketCredits.build_markdown([])
	check(md.begins_with("# Credits") and md.contains("No library entries"), "credits: empty list message")
	var items := [
		{"name": "a.png", "source": {"package_id": "s:1", "title": "Icon Pack", "author": "Lorc", "license": "CC BY 3.0", "license_url": "https://creativecommons.org/licenses/by/3.0/", "attribution": "Icons von Lorc – CC BY 3.0", "page_url": "https://game-icons.net/", "source_name": "game-icons"}},
		{"name": "b.png", "source": {"package_id": "s:1", "title": "Icon Pack", "author": "Lorc", "license": "CC BY 3.0", "attribution": "Icons von Lorc – CC BY 3.0", "page_url": "https://game-icons.net/"}},
		{"name": "forest.ogg", "source": {"author": "Tim", "license": "CC BY-NC-ND 4.0", "page_url": "https://tabletopaudio.com/"}},
		{"name": "own.png", "source": {}},
		{"name": "nosource.png"},
	]
	var entries := MarketCredits.collect(items)
	eq(entries.size(), 2, "credits: grouped by package, items without source skipped")
	md = MarketCredits.build_markdown(items)
	check(md.contains("## CC BY 3.0") and md.contains("**Icon Pack** by Lorc (2 files)") and md.contains("Attribution: Icons von Lorc"), "credits: entry with attribution")
	check(md.contains("## CC BY-NC-ND 4.0") and md.contains("**forest.ogg** by Tim"), "credits: item name as title fallback")
	check(md.find("## CC BY 3.0") < md.find("## CC BY-NC-ND 4.0"), "credits: sorted by license")
	var path := _tmp.path_join("credits.md")
	var n := MarketCredits.export_to(path)
	check(n >= 0 and FileAccess.file_exists(path) and FileAccess.get_file_as_string(path).begins_with("# Credits"), "credits: export works with the current library (%d)" % n)


func test_sources_file() -> void:
	DirAccess.remove_absolute(MarketSources.path())
	var list := MarketSources.load_all()
	var ids: Array = []
	for s in list:
		ids.append(s["id"])
	for must in ["tabletop-audio", "itch-battlemaps", "itch-tokens", "game-icons", "opengameart", "wikimedia-commons", "github-lucide", "freesound", "pixabay",
			"forgotten-adventures", "cartography-assets", "2-minute-tabletop", "czepeku", "tom-cartos", "crosshead", "kenney", "sonniss"]:
		check(ids.has(must), "sources: default " + must)
	check(FileAccess.file_exists(MarketSources.path()), "sources: file seeded")
	check(not bool(MarketSources.find(list, "freesound")["enabled"]) and not bool(MarketSources.find(list, "pixabay")["enabled"]), "sources: key sources disabled by default")
	for id in ["forgotten-adventures", "cartography-assets", "czepeku", "kenney", "sonniss"]:
		check(str(MarketSources.find(list, id)["type"]) == "manual", "sources: %s is a bookmark" % id)
	# user edits survive, removed defaults stay removed, keys never land in the workspace
	var kept: Array = []
	for s in list:
		if s["id"] != "sonniss":
			kept.append(s)
	kept.append(MarketSources.normalize({"id": "mine", "name": "Mein Index", "type": "dmc_index", "url": "https://me.example/index.json", "api_key": "LEAK"}))
	MarketSources.find(kept, "tabletop-audio")["enabled"] = false
	MarketSources.save_all(kept)
	MarketSources.set_api_key("mine", "  secret-key ")
	var again := MarketSources.load_all()
	check(MarketSources.find(again, "sonniss").is_empty(), "sources: removed default stays removed")
	check(not MarketSources.find(again, "mine").is_empty() and MarketSources.find(again, "mine")["url"] == "https://me.example/index.json", "sources: custom source round trip")
	check(not bool(MarketSources.find(again, "tabletop-audio")["enabled"]), "sources: enabled flag round trip")
	eq(MarketSources.find(again, "tabletop-audio")["map"]["tags"], ["track_genre", "tags"], "sources: mapping round trip")
	eq(MarketSources.api_key("mine"), "secret-key", "sources: api key stored trimmed in settings")
	var raw := FileAccess.get_file_as_string(MarketSources.path())
	check(not raw.contains("secret-key") and not raw.contains("LEAK"), "sources: no api key in sources.json")
	MarketSources.set_api_key("mine", "")
	eq(MarketSources.api_key("mine"), "", "sources: api key removed")
	# hand-written bare list is accepted
	Store.write_json(MarketSources.path(), [{"id": "bare", "name": "Bare", "type": "rss", "url": "https://x/feed"}])
	check(not MarketSources.find(MarketSources.load_all(), "bare").is_empty(), "sources: bare list tolerated")
	# dialog helpers
	eq(MarketSourceDialog.validate(MarketSources.normalize({"id": "a", "type": "rss", "url": ""})), "Please enter a URL.", "dialog: url required")
	check(not MarketSourceDialog.validate(MarketSources.normalize({"id": "a", "type": "github_releases", "url": "nope"})).is_empty(), "dialog: github repo required")
	eq(MarketSourceDialog.validate(MarketSources.normalize({"id": "a", "type": "html_opengraph", "urls": ["https://x.org/a"]})), "", "dialog: opengraph urls ok")
	DirAccess.remove_absolute(MarketSources.path())


func test_thumbs_decode() -> void:
	var img := Image.create(8, 6, false, Image.FORMAT_RGBA8)
	img.fill(Color.RED)
	var png := MarketThumbs.image_from_bytes(img.save_png_to_buffer())
	check(png != null and png.get_width() == 8 and png.get_height() == 6, "thumbs: png sniffed")
	var jpg := MarketThumbs.image_from_bytes(img.save_jpg_to_buffer())
	check(jpg != null and jpg.get_width() == 8, "thumbs: jpg sniffed")
	var webp := MarketThumbs.image_from_bytes(img.save_webp_to_buffer())
	check(webp != null and webp.get_width() == 8, "thumbs: webp sniffed")
	check(MarketThumbs.image_from_bytes("<html>not an image, just a login page</html>".to_utf8_buffer()) == null, "thumbs: html rejected")
	check(MarketThumbs.image_from_bytes(PackedByteArray([1, 2, 3])) == null, "thumbs: garbage rejected")

# ================================================================ listing (cache, local files)

func test_listing_cache_and_local() -> void:
	var path := ProjectSettings.globalize_path("res://market/examples/dmc_index.example.json")
	var src := MarketSources.normalize({"id": "local", "name": "Lokal", "type": "dmc_index", "url": path})
	var res: Dictionary = await MarketListing.fetch_page(src)
	eq((res["packages"] as Array).size(), 3, "listing: local index file")
	check(str(res["packages"][0]["thumbnail_url"]).ends_with("market/examples/thumbs/forest-roads.webp"), "listing: relative path next to a local index")
	# offline + no cache -> friendly error; cached body is served (and marked stale when expired)
	var url := "https://offline.example/feed.xml"
	var rss := MarketSources.normalize({"id": "off", "name": "Off", "type": "rss", "url": url})
	res = await MarketListing.fetch_page(rss)
	check(not str(res["error"]).is_empty() and (res["packages"] as Array).is_empty(), "listing: offline without cache")
	Store.write_json(MarketListing._cache_path(url), {"url": url, "fetched": Time.get_unix_time_from_system(), "etag": "\"e\"", "last_modified": "", "body": PLAIN_RSS}, false)
	res = await MarketListing.fetch_page(rss)
	check((res["packages"] as Array).size() == 2 and res["from_cache"] and not res["stale"] and res["error"] == "", "listing: fresh cache hit")
	Store.write_json(MarketListing._cache_path(url), {"url": url, "fetched": 1000.0, "etag": "\"e\"", "last_modified": "", "body": PLAIN_RSS}, false)
	res = await MarketListing.fetch_page(rss)
	check((res["packages"] as Array).size() == 2 and res["stale"] and str(res["error"]).contains("Offline"), "listing: expired cache served as stale when offline")
	# manual + needs_key never touch the network
	res = await MarketListing.fetch_page(_default("kenney"))
	eq((res["packages"] as Array).size(), 1, "listing: manual card")
	res = await MarketListing.fetch_page(_default("freesound"))
	check(str(res["error"]).contains("API key"), "listing: missing key reported")

# ================================================================ Downloads autoload

func _wait_for(cond: Callable, seconds: float = 8.0) -> bool:
	var until := Time.get_ticks_msec() + int(seconds * 1000.0)
	while Time.get_ticks_msec() < until:
		if cond.call():
			return true
		await get_tree().process_frame
	return bool(cond.call())


func test_downloads_autoload() -> void:
	var server := FakeServer.new()
	var data := make_data(6000)
	var u1 := "https://dl.example/a/pack-one.zip"
	var u2 := "https://dl.example/a/pack-two.zip"
	var u3 := "https://dl.example/a/broken.zip"
	server.routes[u1] = file_route(data)
	server.routes[u2] = file_route(data, {"cut_first": 2500})
	var old_factory: Callable = Downloads.transport_factory
	var old_opts: Dictionary = Downloads.engine_options
	Downloads.transport_factory = func() -> Variant: return FakeTransport.new(server)
	Downloads.engine_options = {"backoff_base_ms": 5, "max_attempts": 2}
	var dir := _tmp.path_join("queue")
	Store.remove_recursive(dir)
	var finished: Array = []
	var on_finished := func(j: Dictionary) -> void: finished.append(str(j["id"]))
	Downloads.job_finished.connect(on_finished)

	# ---- queue persistence round trip (nothing starts while autostart is off)
	Downloads.autostart = false
	var pkg := MarketPkg.make("src", "p1")
	pkg["title"] = "Paket Eins"
	pkg["version"] = "1.0"
	pkg["license"] = MarketPkg.license("CC0")
	var id1: String = Downloads.enqueue(u1, {"dest_dir": dir, "sha256": sha(data), "package": pkg, "size": 6000})
	var id2: String = Downloads.enqueue(u2, {"dest_dir": dir, "title": "Zwei"})
	check(not id1.is_empty() and not id2.is_empty() and id1 != id2, "downloads: enqueue returns ids")
	eq(Downloads.enqueue(u1, {"dest_dir": dir}), id1, "downloads: same url is not queued twice")
	eq(Downloads.enqueue("not a url"), "", "downloads: invalid url rejected")
	var j1: Dictionary = Downloads.get_job(id1)
	eq([j1["state"], j1["filename"], j1["title"], j1["total"], j1["host"]], ["queued", "pack-one.zip", "Paket Eins", 6000, "dl.example"], "downloads: job fields")
	eq(j1["provenance"]["license"], "CC0", "downloads: provenance from package")
	eq(Downloads.active_count(), 2, "downloads: active count")
	Downloads.pause(id2)
	eq(Downloads.get_job(id2)["state"], "paused", "downloads: pause queued job")
	Downloads._save_now()
	var raw: Variant = Store.read_json(App.ws("market", "downloads.json"), {})
	check(raw is Dictionary and (raw["jobs"] as Array).size() >= 2, "downloads: queue file written")
	# simulate a crash while job 1 was downloading, then a restart
	for j: Dictionary in raw["jobs"]:
		if j["id"] == id1:
			j["state"] = "downloading"
			j["bytes"] = 1234
	Store.write_json(App.ws("market", "downloads.json"), raw)
	Downloads._load()
	j1 = Downloads.get_job(id1)
	eq(j1["state"], "queued", "downloads: interrupted job is queued again after restart")
	eq([j1["url"], j1["dest"], j1["sha256"], j1["bytes"], j1["package"]["title"]], [u1, dir.path_join("pack-one.zip"), sha(data), 1234, "Paket Eins"], "downloads: job survives the round trip")
	eq(Downloads.get_job(id2)["state"], "paused", "downloads: paused job stays paused after restart")
	eq(Downloads.jobs().size() >= 2, true, "downloads: jobs() after reload")

	# ---- run: job 1 downloads + verifies, job 2 resumes after a dropped connection
	Downloads.autostart = true
	Downloads._pump()
	check(await _wait_for(func() -> bool: return finished.has(id1)), "downloads: job 1 finishes")
	j1 = Downloads.get_job(id1)
	eq(j1["state"], "done", "downloads: job 1 done (%s)" % j1["error"])
	eq(FileAccess.get_file_as_bytes(str(j1["dest"])), data, "downloads: file content")
	eq(j1["sha256_actual"], sha(data), "downloads: actual checksum stored")
	check(Downloads.is_installed("src:p1") and Downloads.installed_version("src:p1") == "1.0", "downloads: package marked installed")
	check(not finished.has(id2) and Downloads.get_job(id2)["state"] == "paused", "downloads: paused job did not start")
	Downloads.resume(id2)
	check(await _wait_for(func() -> bool: return finished.has(id2)), "downloads: job 2 finishes")
	eq(Downloads.get_job(id2)["state"], "done", "downloads: job 2 done after retry")
	eq(server.log.filter(func(r: Dictionary) -> bool: return r["url"] == u2 and int(r["range"]) == 2500).size(), 1, "downloads: job 2 resumed with Range")
	eq(Downloads.active_count(), 0, "downloads: nothing active")

	# ---- failure, retry, cancel, clear
	var id3: String = Downloads.enqueue(u3, {"dest_dir": dir})
	check(await _wait_for(func() -> bool: return finished.has(id3)), "downloads: job 3 ends")
	var j3: Dictionary = Downloads.get_job(id3)
	check(j3["state"] == "failed" and str(j3["error"]).contains("404"), "downloads: failed job keeps the error")
	server.routes[u3] = file_route(data)
	finished.clear()
	Downloads.retry(id3)
	check(await _wait_for(func() -> bool: return finished.has(id3)), "downloads: retry ends")
	eq(Downloads.get_job(id3)["state"], "done", "downloads: retry succeeds")
	Downloads.autostart = false
	var id4: String = Downloads.enqueue("https://dl.example/a/never.zip", {"dest_dir": dir})
	Downloads.cancel(id4)
	eq(Downloads.get_job(id4)["state"], "canceled", "downloads: cancel queued job")
	Downloads.retry(id4)
	eq(Downloads.get_job(id4)["state"], "queued", "downloads: retry canceled job")
	Downloads.remove(id4)
	check(Downloads.get_job(id4).is_empty(), "downloads: remove")
	# max 2 per host / 3 parallel
	var per_host: Array = []
	for i in 5:
		per_host.append(Downloads.enqueue("https://dl.example/q/%d.zip" % i, {"dest_dir": dir}))
	var other: String = Downloads.enqueue("https://other.example/q/x.zip", {"dest_dir": dir})
	eq(MarketDownloadsPanel.status_text(Downloads.get_job(other)), "Queued", "downloads: status text")
	for id: String in per_host:
		Downloads.remove(id)
	Downloads.remove(other)
	Downloads.clear_finished()
	eq(Downloads.jobs().size(), 0, "downloads: clear_finished")
	Downloads.autostart = true
	Downloads.job_finished.disconnect(on_finished)
	Downloads.transport_factory = old_factory
	Downloads.engine_options = old_opts
	eq(MarketDownloadsPanel.status_text({"state": "downloading", "bytes": 1048576, "total": 4194304, "speed": 524288.0, "eta": 6.0}),
		"Downloading · %s of %s · %s/s · 0:06 min left" % [Store.human_size(1048576), Store.human_size(4194304), Store.human_size(524288)], "downloads: progress text")

# ================================================================ view

func test_view() -> void:
	var path := ProjectSettings.globalize_path("res://market/examples/dmc_index.example.json")
	var fixture := MarketSources.normalize({"id": "fixture", "name": "Fixture-Index", "type": "dmc_index", "url": path, "description": "Testquelle"})
	var bookmark := MarketSources.normalize({"id": "bm", "name": "Bookmark", "type": "manual", "url": "https://example.org/", "description": "Nur im Browser", "content_types": ["map"]})
	var disabled := MarketSources.normalize({"id": "nokey", "name": "Braucht Key", "type": "json_map", "url": "https://api.example/?q={query}&key={key}", "needs_key": true, "enabled": false})
	MarketSources.save_all([fixture, bookmark, disabled])
	var view: Control = (load("res://market/market_view.gd") as GDScript).new()
	view.size = Vector2(1500, 900)
	get_tree().root.add_child(view)
	check(await _wait_for(func() -> bool: return (view.get("_cards") as Dictionary).size() == 4, 5.0), "view: cards for fixture + bookmark (%d)" % (view.get("_cards") as Dictionary).size())
	var cards: Dictionary = view.get("_cards")
	check(cards.has("fixture:forest-roads") and cards.has("bm:bookmark"), "view: card ids")
	await get_tree().process_frame
	await get_tree().process_frame
	if cards.has("fixture:forest-roads"):
		var card: Control = cards["fixture:forest-roads"]
		# cards stretch between CARD_MIN_W and CARD_MAX_W so that the columns fill the grid width
		check(card.size.x >= 168.0 and card.size.x <= 320.0 and card.size.y > 180.0, "view: card layout size %s" % str(card.size))
		var widths := {}
		for cid: String in cards:
			widths[int((cards[cid] as Control).size.x)] = true
		eq(widths.size(), 1, "view: all cards share one width")
		check(view.get_global_rect().encloses(card.get_global_rect()), "view: card inside the view")
	# rows + status
	var rows: Dictionary = view.get("_rows")
	check(rows.has("") and rows.has("fixture") and rows.has("bm") and rows.has("nokey"), "view: source rows")
	eq((rows["nokey"]["status"] as Label).text, "API key missing", "view: missing key status")
	check((rows["fixture"]["status"] as Label).text.begins_with("3+"), "view: package count status (%s)" % (rows["fixture"]["status"] as Label).text)
	# search (local) + filters
	(view.get("_search") as LineEdit).text = "taverne"
	view.call("_apply_search")
	await get_tree().process_frame
	eq((view.get("_cards") as Dictionary).size(), 1, "view: local search")
	(view.get("_search") as LineEdit).text = ""
	view.call("_apply_search")
	await get_tree().process_frame
	(view.get("_type_filter") as Dictionary)["sound"] = true
	view.call("_filters_changed")
	await get_tree().process_frame
	eq((view.get("_cards") as Dictionary).keys(), ["fixture:tavern-ambience"], "view: content type filter")
	(view.get("_type_filter") as Dictionary).clear()
	view.set("_license_filter", "cc0")
	view.call("_filters_changed")
	await get_tree().process_frame
	eq((view.get("_cards") as Dictionary).keys(), ["fixture:tavern-ambience"], "view: license filter")
	view.set("_license_filter", "")
	view.call("_filters_changed")
	await get_tree().process_frame
	eq((view.get("_cards") as Dictionary).size(), 4, "view: filters cleared")
	# select a source
	view.call("_select_source", "bm")
	await get_tree().process_frame
	eq((view.get("_cards") as Dictionary).keys(), ["bm:bookmark"], "view: source selection")
	view.call("_select_source", "")
	await get_tree().process_frame
	# detail pane
	var tavern: Dictionary = (view.get("_cards") as Dictionary)["fixture:tavern-ambience"].get("pkg")
	view.call("_select_package", tavern)
	await get_tree().process_frame
	var detail: Control = view.get("_detail")
	check(detail.is_visible_in_tree() and detail.size.x >= 300.0, "view: detail pane visible")
	var checks: Dictionary = view.get("_dl_checks")
	eq(checks.size(), 2, "view: selectable downloads")
	eq([(checks.values()[0] as CheckBox).button_pressed, (checks.values()[1] as CheckBox).button_pressed], [true, true], "view: distinct named files are all preselected")
	check(view.get("_play_btn") != null, "view: audio preview button for audio packages")
	# multi-file package: file list with types, select by type, button follows the selection
	var local_forest: Dictionary = (view.get("_cards") as Dictionary)["fixture:forest-roads"].get("pkg")
	check(MarketPkg.direct_downloads(local_forest).is_empty(), "view: files of a local test index resolve to local paths and are not direct downloads")
	var online: Dictionary = MarketAdapters.parse(fixture, FileAccess.get_file_as_string(path), {"url": "https://example.org/dmc/index.json"})
	var forest: Dictionary = online["packages"][0]
	view.call("_select_package", forest)
	await get_tree().process_frame
	checks = view.get("_dl_checks")
	eq(checks.size(), 5, "view: every file of the package listed")
	var dl_btn: Button = view.get("_dl_btn")
	check(dl_btn != null and dl_btn.text.contains("5 files"), "view: download button counts the selection (%s)" % (dl_btn.text if dl_btn != null else "null"))
	view.call("_select_files", func(d: Dictionary) -> bool: return str(d.get("type", "")) == "image")
	var on: Array = []
	for u: String in checks:
		if (checks[u] as CheckBox).button_pressed:
			on.append(str(u).get_file())
	eq(on, ["forest-roads-day.jpg", "forest-roads-night.jpg", "forest-roads-gridless.webp"], "view: select by type")
	check(dl_btn.text.contains("3 files"), "view: button text after select by type")
	view.call("_select_files", func(_d: Dictionary) -> bool: return false)
	check(dl_btn.disabled, "view: nothing selected disables the download button")
	check((view.get("_file_meta") as Dictionary).size() == 5, "view: meta line per file")
	view.call("open", {"tab": "sources"})
	var rail_add: Button = view.get("_add_source_btn")
	check(rail_add != null and rail_add.is_visible_in_tree(), "view: add-source button in the Sources tab")
	(view.get("_tabs") as AppTabs).select("browse", true)
	var paid: Dictionary = (view.get("_cards") as Dictionary)["fixture:dungeon-props"].get("pkg")
	view.call("_select_package", paid)
	await get_tree().process_frame
	check((view.get("_dl_checks") as Dictionary).is_empty() and view.get("_play_btn") == null, "view: login package has no direct download")
	check(view.call("handle_files_dropped", PackedStringArray()) == false, "view: empty drop not claimed")
	view.call("_select_package", {})
	check(not detail.is_visible_in_tree(), "view: detail closes")
	check(view.call("handle_files_dropped", PackedStringArray(["/tmp/x.zip"])) == false, "view: drop without selection goes to the default handler")
	# found-files banner (watched folder result)
	var f := _tmp.path_join("found.zip")
	Store.write_text(f, "zipdata")
	(view.get("_found") as Array).append({"path": f, "pkg": paid})
	view.call("_update_found")
	eq((view.get("_found_box") as Control).get_child_count(), 1, "view: watched-folder banner")
	(view.get("_found") as Array).clear()
	view.call("_update_found")
	check(not bool(view.call("_watch_active")), "view: folder watch is off by default")
	# tabs
	view.call("open", {"tab": "downloads"})
	await get_tree().process_frame
	check((view.get("_downloads") as Control).visible and not (view.get("_browse") as Control).visible, "view: open({tab=downloads})")
	view.call("open", {"tab": "sources"})
	check((view.get("_sources_page") as Control).visible and not (view.get("_browse") as Control).visible, "view: open({tab=sources})")
	view.call("open", {"source_id": "fixture", "query": "wald"})
	await get_tree().process_frame
	eq((view.get("_cards") as Dictionary).keys(), ["fixture:forest-roads"], "view: open({source_id, query})")
	# credits export works even with an empty library
	var out := _tmp.path_join("Credits")
	var n: int = view.call("export_credits_to", out)
	check(n >= 0 and FileAccess.get_file_as_string(out + ".md").begins_with("# Credits"), "view: credits export (%d)" % n)
	# source dialog form round trip
	var form := MarketSourceDialog.new()
	form.set("_src", MarketSources.find(MarketSources.defaults(), "tabletop-audio"))
	form.call("_build")
	get_tree().root.add_child(form)
	var collected: Dictionary = form.call("collect")
	eq(collected["map"], MarketSources.find(MarketSources.defaults(), "tabletop-audio")["map"], "dialog: untouched mapping is preserved")
	eq([collected["type"], collected["url"], collected["paging"]["type"]], ["json_map", "https://tabletopaudio.com/tta_data", "none"], "dialog: collected basics")
	((form.get("_map_edits") as Dictionary)["tags"] as LineEdit).text = "genres, moods"
	((form.get("_map_edits") as Dictionary)["author"] as LineEdit).text = "artist.name"
	collected = form.call("collect")
	eq([collected["map"]["tags"], collected["map"]["author"]], [["genres", "moods"], "artist.name"], "dialog: edited mapping fields")
	eq(MarketSourceDialog.describe_test({"packages": [], "error": ""}).contains("returns no packages"), true, "dialog: empty test result text")
	form.queue_free()
	view.queue_free()
	await get_tree().process_frame
	DirAccess.remove_absolute(MarketSources.path())

# ================================================================ wave 5: untrusted SVG, task joins

## Regression (review blocker): a truncated SVG body crashed the engine's rasteriser.
func test_svg_untrusted() -> void:
	var truncated := "<?xml version=\"1.0\"?><svg xmlns=\"http://www.w3.org/2000/svg\" width=\"24\" height=\"24\"><path d=\"M12 2v20\"/><circle cx=".to_utf8_buffer()
	check(not bool(MarketThumbs.svg_check(truncated)["ok"]), "svg: truncated document rejected")
	check(MarketThumbs.image_from_bytes(truncated) == null, "svg: truncated body decodes to null instead of crashing")
	var good := "<?xml version=\"1.0\"?>\n<!-- icon --><svg xmlns=\"http://www.w3.org/2000/svg\" width=\"24\" height=\"24\" viewBox=\"0 0 24 24\"><g fill='red'><path d=\"M12 2v20 L4 4z\"/><circle cx=\"12\" cy=\"12\" r=\"4\"/></g></svg>\n".to_utf8_buffer()
	var chk := MarketThumbs.svg_check(good)
	check(bool(chk["ok"]) and is_equal_approx(float(chk["scale"]), 1.0), "svg: well-formed icon accepted (%s)" % chk["reason"])
	var img := MarketThumbs.image_from_bytes(good)
	check(img != null and img.get_width() == 24, "svg: valid svg still decodes")
	var huge := "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"100000\" height=\"50000\"><rect width=\"10\" height=\"10\"/></svg>".to_utf8_buffer()
	var hc := MarketThumbs.svg_check(huge)
	check(bool(hc["ok"]) and float(hc["scale"]) * 100000.0 <= 1024.5, "svg: raster size capped")
	for bad: String in [
		"<svg><g></svg>",                                              # unbalanced
		"<svg width=\"10\" height='10'><path d=\"M0 0 <x\"/></svg>",   # < in attribute
		"<svg><path d=\"M0 0 url(evil)\"/></svg>",                      # path grammar
		"<!DOCTYPE svg [<!ENTITY a \"aaaa\">]><svg>&a;</svg>",          # entities
		"<html><svg></svg></html>",                                    # root not svg
		"<svg></svg><svg></svg>",                                      # second root
		"<svg width=10></svg>",                                        # unquoted
		"<svg><!-- open </svg>",                                       # comment
		"<svg/>trailing",                                              # text after root
	]:
		check(not bool(MarketThumbs.svg_check(bad.to_utf8_buffer())["ok"]), "svg: rejected %s" % bad)


## Regression (review-perf): decode tasks were never joined (finished tasks kept their bodies).
func test_thumb_tasks_joined() -> void:
	var img := Image.create(4, 4, false, Image.FORMAT_RGBA8)
	img.fill(Color.BLUE)
	var paths: Array = []
	for i in 3:
		var p := _tmp.path_join("thumb_%d.png" % i)
		img.save_png(p)
		DirAccess.remove_absolute(MarketThumbs.cache_path(p))
		paths.append(p)
	var got: Array = []
	for p: String in paths:
		MarketThumbs.request(p, func(tex: Texture2D) -> void: got.append(tex))
	check(await _wait_for(func() -> bool: return got.size() == 3, 5.0), "thumbs: local files decoded")
	MarketThumbs.shutdown()
	eq(MarketThumbs.unjoined_tasks(), 0, "thumbs: every pool task joined")

# ================================================================ wave 5: several files per package

func test_multi_file_model() -> void:
	eq(MarketPkg.file_type_of("a.ogg"), "audio", "file type audio")
	eq(MarketPkg.file_type_of("a.bin", "image/png"), "image", "file type by mime")
	eq(MarketPkg.file_type_of("Guide.PDF"), "document", "file type pdf")
	eq(MarketPkg.file_type_of("x.dungeondraft_pack"), "pack", "file type pack")
	eq(MarketPkg.file_type_of("x.dd2vtt"), "vtt", "file type vtt")
	eq(MarketPkg.file_type_of("x.zip"), "archive", "file type zip")
	eq(MarketPkg.file_type_of("x.exe"), "other", "file type other")
	eq(MarketPkg.alternative_base("game-icons.net.svg.zip"), "game-icons.net", "alternative base double ext")
	eq(MarketPkg.alternative_base("map.night.png"), "map.night", "alternative base keeps dots of the name")
	check(MarketPkg.importable("a.png") and MarketPkg.importable("b.zip") and not MarketPkg.importable("c.pdf") and not MarketPkg.importable("d.exe"), "importable")
	eq([MarketPkg.parse_size("18 MB"), MarketPkg.parse_size("2,5 kB"), MarketPkg.parse_size("nope")], [18874368, 2560, 0], "parse size")
	var d := MarketPkg.download("https://x/Night%20Map.jpg", "", 10, "", "", false, "Night", "<b>Moon</b>light")
	eq([d["filename"], d["name"], d["label"], d["description"], d["type"]], ["Night Map.jpg", "Night", "Night", "Moonlight", "image"], "download entry fields")
	eq(MarketPkg.file_name(MarketPkg.download("https://x/a.ogg")), "a.ogg", "file name falls back to the file name")
	# default selection: alternatives (same base name / flag), installed files left out
	var p := MarketPkg.make("s", "alt")
	p["download_urls"] = [MarketPkg.download("https://x/icons.svg.zip"), MarketPkg.download("https://x/icons.png.zip"), MarketPkg.download("https://x/readme.pdf")]
	eq(MarketPkg.default_selection(p).values(), [true, false, true], "selection: format alternatives preselect the first")
	p["alternatives"] = true
	eq(MarketPkg.default_selection(p).values(), [true, false, false], "selection: package flagged as alternatives")
	p["alternatives"] = false
	eq(MarketPkg.default_selection(p, {"icons.svg.zip": {}}).values(), [false, true, true], "selection: installed files left out")
	eq(MarketPkg.default_selection(p, {"icons.svg.zip": {}, "icons.png.zip": {}, "readme.pdf": {}}).values(), [true, false, true], "selection: all installed -> normal selection again")


const ITCH_PAGE := """<html><body><div class="uploads"><p>Click download now to get access to the following files:</p><div id="upload_list_1" class="upload_list_widget base_widget"><div class="upload"><div class="info_column"><div class="upload_name"><strong class="name" title="Sea Ghost Map Pack.zip">Sea Ghost Map Pack.zip</strong> <span class="file_size"><span>18 MB</span></span> <span class="download_platforms"></span></div></div></div><div class="upload"><div class="info_column"><div class="upload_name"><strong class="name" title="Sea Ghost Source Files.zip">Sea Ghost Source Files.zip</strong> <span class="file_size"><span>2.1 MB</span></span> <span class="download_platforms"></span></div><div class="min_price">if you pay <strong class="file_price">$5 USD</strong> or more</div></div></div></div></div><div id="game_comments_1" class="game_comments_widget base_widget"></div></body></html>"""

const OGA_FILES := """<html><head><meta property="og:title" content="Tavern pack"/><meta property="og:image" content="https://x.org/prev.png"/></head><body>
<a href="/files/tavern-day.png">Tavern (day)</a> <a href="/files/tavern-night.png" title="Night variant with candles">Night</a>
<a href="/files/prev.png"><img src="/files/prev_small.png"></a> <a href="/files/rules.pdf">Rules sheet</a>
<a href="/files/tavern-pack.zip">download</a> <a href="/files/loop.ogg">loop.ogg</a></body></html>"""

const FS := """{"results":[{"id":42,"name":"Rain on roof","username":"ann","license":"http://creativecommons.org/publicdomain/zero/1.0/","tags":["rain"],"description":"Rain","filesize":100,
"url":"https://freesound.org/s/42/","previews":{"preview-hq-mp3":"https://cdn.fs/42-hq.mp3","preview-lq-mp3":"https://cdn.fs/42-lq.mp3","preview-hq-ogg":"https://cdn.fs/42-hq.ogg","preview-lq-ogg":"https://cdn.fs/42-lq.ogg"},"images":{}}]}"""

func test_multi_file_adapters() -> void:
	# github: asset label becomes the file name
	var gh_src := MarketSources.normalize({"id": "gh", "name": "GH", "type": "github_releases", "url": "o/packs"})
	var gh := GH.replace("\"name\":\"readme.txt\",", "\"name\":\"readme.txt\",\"label\":\"Read me first\",")
	var gp: Array = MarketAdapters.parse(gh_src, gh)["packages"]
	eq([gp[0]["download_urls"][0]["name"], gp[0]["download_urls"][1]["name"], gp[0]["download_urls"][1]["type"]], ["packs-1.2.0.zip", "Read me first", "document"], "github: asset names / label / type")
	# itch.io store page uploads (browser only)
	var ups := MarketAdapters.parse_itch_uploads(ITCH_PAGE, "https://franz.itch.io/sea-ghost/")
	eq(ups.size(), 2, "itch: uploads listed")
	if ups.size() == 2:
		eq([ups[0]["filename"], ups[0]["size"], ups[0]["requires_login"], ups[1]["description"]], ["Sea Ghost Map Pack.zip", 18874368, true, "if you pay $5 USD or more"], "itch: upload fields")
		check(ups[0]["url"] != ups[1]["url"], "itch: distinct keys per upload")
	eq(MarketAdapters.parse_itch_uploads("<html>no uploads</html>", "https://x.itch.io/y").size(), 0, "itch: page without uploads")
	# generic page: link texts become names, text links to images / PDFs count, wrapped previews not
	var og := MarketSources.normalize({"id": "og", "name": "OG", "type": "html_opengraph", "urls": ["https://x.org/p"]})
	var op: Dictionary = MarketAdapters.parse(og, OGA_FILES, {"url": "https://x.org/p"})["packages"][0]
	var names: Array = []
	for d: Dictionary in op["download_urls"]:
		names.append(MarketPkg.file_name(d))
	eq(names, ["Tavern (day)", "Night", "Rules sheet", "tavern-pack.zip", "loop.ogg"], "og: named file links")
	eq(op["download_urls"][1]["description"], "Night variant with candles", "og: title attribute as description")
	# json_map `files`: object of URLs (keys = names) and list of fixed specs
	var jm := MarketSources.normalize({"id": "jm", "name": "JM", "type": "json_map", "url": "https://api.x/", "map": {"items_path": "results", "id": "id", "title": "name",
		"files": {"path": "previews"}}})
	var jp: Dictionary = MarketAdapters.parse(jm, FS)["packages"][0]
	eq((jp["download_urls"] as Array).size(), 4, "json_map files: object of urls")
	check(str(jp["download_urls"][0]["name"]).begins_with("Preview"), "json_map files: key as name (%s)" % jp["download_urls"][0]["name"])
	var fs: Dictionary = MarketAdapters.parse(_default("freesound"), FS)["packages"][0]
	eq([(fs["download_urls"] as Array).size(), fs["download_urls"][0]["filename"], fs["download_urls"][1]["filename"], fs["download_urls"][0]["name"]],
		[2, "Rain on roof.mp3", "Rain on roof.ogg", "HQ preview (MP3)"], "freesound: two named previews")
	eq(MarketPkg.default_selection(fs).values(), [true, false], "freesound: format alternatives")
	check(bool(MarketAdapters.capabilities(_default("freesound"))["direct_download"]), "freesound: files count as direct downloads")
	var px: Dictionary = MarketAdapters.parse(_default("pixabay"), "{\"hits\":[{\"id\":1,\"tags\":\"castle\",\"largeImageURL\":\"https://px/1_1280.jpg\",\"webformatURL\":\"https://px/1_640.jpg\"}]}")["packages"][0]
	eq([(px["download_urls"] as Array).size(), px["download_urls"][0]["name"], px["alternatives"]], [2, "Large (1280 px)", true], "pixabay: sizes as named alternatives")
	# user-maintained source: several named file URLs
	var lines := "Day | https://me.example/day.jpg | Bright\nhttps://me.example/night.jpg | Night\nhttps://me.example/raw.zip\n\n  \nnot a url"
	var dls := MarketSourceDialog.parse_download_lines(lines, [{"url": "https://me.example/raw.zip", "sha256": "abc"}])
	eq(dls.size(), 3, "manual lines: three files")
	eq([dls[0]["label"], dls[0]["description"], dls[1]["label"], dls[2]["sha256"], dls[2].has("label")], ["Day", "Bright", "Night", "abc", false], "manual lines: names, descriptions, kept fields")
	eq(MarketSourceDialog.parse_download_lines(MarketSourceDialog.format_download_lines(dls)), MarketSourceDialog.parse_download_lines(lines), "manual lines: round trip")
	var man := MarketSources.normalize({"id": "mine", "name": "Mine", "type": "manual", "url": "https://me.example/", "downloads": dls})
	var mp: Dictionary = MarketAdapters.parse(man, "")["packages"][0]
	eq([MarketPkg.direct_downloads(mp).size(), MarketPkg.file_name(mp["download_urls"][0]), mp["download_urls"][0]["description"]], [3, "Day", "Bright"], "manual: named files")
	# built-in sources of older workspaces get the new file lists (additive)
	var old_fs := _default("freesound")
	(old_fs["map"] as Dictionary).erase("files")
	(old_fs["map"] as Dictionary)["title"] = "custom_title"
	check(MarketSources.upgrade_builtin(old_fs) and (old_fs["map"] as Dictionary).has("files") and old_fs["map"]["title"] == "custom_title", "sources: builtin upgrade adds files, keeps edits")
	check(not MarketSources.upgrade_builtin(old_fs), "sources: upgrade is idempotent")

## Regression (review): the 50 starter assets were credited as one work named after one item.
func test_credits_groups() -> void:
	var items: Array = []
	for n in ["Torch", "Barrel", "Crate"]:
		items.append({"name": n, "collection": "starter", "source": {"source_id": "starter", "author": "Table Imp", "license": "CC0 1.0", "attribution": "Table Imp starter content (CC0)"}})
	items.append({"name": "Lone", "collection": "local", "source": {"author": "Ann", "license": "CC0 1.0", "page_url": "https://ann.example/lone"}})
	var entries := MarketCredits.collect(items, {"starter": "Starter content"})
	var titles: Array = []
	for e in entries:
		titles.append(e["title"])
	check(titles.has("Starter content") and not titles.has("Torch"), "credits: group named after its collection (%s)" % str(titles))
	check(titles.has("Lone"), "credits: single untitled item keeps its name")
	var md := MarketCredits.build_markdown(items, {"starter": "Starter content"})
	check(md.contains("**Starter content** by Table Imp (3 files)"), "credits: markdown group line")
	var no_col := MarketCredits.collect(items.slice(0, 3))
	eq(no_col[0]["title"], "Various files", "credits: neutral title without collection name / source name")


func test_multi_file_downloads() -> void:
	var server := FakeServer.new()
	var png := Image.create(6, 6, false, Image.FORMAT_RGBA8)
	png.fill(Color.GREEN)
	var png_day := png.save_png_to_buffer()
	png.fill(Color.DARK_BLUE)
	var png_night := png.save_png_to_buffer()
	var pdf := make_data(900, 3)
	var u_day := "https://files.example/mf/tavern-day.png"
	var u_night := "https://files.example/mf/tavern-night.png"
	var u_pdf := "https://files.example/mf/guide.pdf"
	server.routes[u_day] = file_route(png_day)
	server.routes[u_pdf] = file_route(pdf)
	var old_factory: Callable = Downloads.transport_factory
	var old_opts: Dictionary = Downloads.engine_options
	Downloads.transport_factory = func() -> Variant: return FakeTransport.new(server)
	Downloads.engine_options = {"backoff_base_ms": 5, "max_attempts": 1}
	var pkg := MarketPkg.make("mf", "tavern")
	pkg["title"] = "Tavern Variants"
	pkg["version"] = "2"
	pkg["license"] = MarketPkg.license("CC0")
	pkg["download_urls"] = [
		MarketPkg.download(u_day, "", png_day.size(), "", "", false, "Tavern by day"),
		MarketPkg.download(u_night, "", png_night.size()),
		MarketPkg.download(u_pdf, "", pdf.size(), "", "", false, "Guide"),
	]
	var finished: Array = []
	var on_finished := func(j: Dictionary) -> void: finished.append(str(j["id"]))
	Downloads.job_finished.connect(on_finished)
	var ids: PackedStringArray = Downloads.enqueue_package(pkg, [], true)
	eq(ids.size(), 3, "multi: one job per file")
	var jobs := Downloads.group_jobs("mf:tavern")
	eq(jobs.size(), 3, "multi: jobs grouped by package")
	eq([jobs[0]["title"], jobs[1]["title"], jobs[0]["group_title"], jobs[2]["file_type"]], ["Tavern by day", "tavern-night.png", "Tavern Variants", "document"], "multi: named jobs")
	check(await _wait_for(func() -> bool: return finished.size() >= 3, 8.0), "multi: all jobs end")
	jobs = Downloads.group_jobs("mf:tavern")
	eq([jobs[0]["state"], jobs[1]["state"], jobs[2]["state"]], ["done", "failed", "done"], "multi: per-file states (night is missing on the server)")
	check(bool(jobs[2].get("kept", false)) and MarketDownloadsPanel.status_text(jobs[2]).contains("kept in the downloads folder"), "multi: pdf kept, not imported")
	var sum := Downloads.summarize(jobs)
	eq([sum["files"], sum["done"], sum["failed"], sum["active"]], [3, 2, 1, 0], "multi: summary")
	eq(MarketDownloadsPanel.group_status_text(sum).begins_with("2 of 3 files"), true, "multi: group status text")
	# regression: the button key formatted booleans with %d ("a number is required" error on every group row)
	eq(MarketDownloadsPanel.group_button_key(sum), "0|0|1|1", "multi: group button key")
	var inst: Dictionary = Downloads.installed_files("mf:tavern")
	check(inst.has("tavern-day.png") and inst.has("guide.pdf") and not inst.has("tavern-night.png"), "multi: installed files recorded per file (%s)" % str(inst.keys()))
	var missing: Array = Downloads.missing_files(pkg)
	eq(missing.size(), 1, "multi: one file still missing")
	eq(MarketPkg.default_selection(pkg, inst).values(), [false, true, false], "multi: only the missing file is preselected later")
	# the image went into the package's own collection under its own name
	var col: String = Downloads.package_collection("mf:tavern")
	check(not col.is_empty(), "multi: package collection created")
	await Library.wait_idle()      # the starter content is still being made: on a busy machine that takes longer than the wait below
	check(await _wait_for(func() -> bool: return Library.query({"collection": col}).size() >= 1, 8.0), "multi: file imported into the package collection")
	var names: Array = []
	for it: Dictionary in Library.query({"collection": col}):
		names.append(str(it["name"]))
	eq(names, ["Tavern by day"], "multi: item keeps the file's name")
	# fetch the rest later: the missing file arrives, same collection
	server.routes[u_night] = file_route(png_night)
	finished.clear()
	Downloads.retry_group("mf:tavern")
	check(await _wait_for(func() -> bool: return finished.size() >= 1, 8.0), "multi: retry of the failed file ends")
	check(Downloads.missing_files(pkg).is_empty(), "multi: nothing missing after retry")
	check(await _wait_for(func() -> bool: return Library.query({"collection": col}).size() >= 2, 8.0), "multi: second image in the same collection")
	# group actions
	Downloads.autostart = false
	var ids2: PackedStringArray = Downloads.enqueue_package(pkg, [u_night, u_pdf].map(func(u: String) -> String: return u.replace("/mf/", "/mf2/")), true)
	eq(ids2.size(), 0, "multi: only_urls filters by url")
	var p2 := pkg.duplicate(true)
	p2["id"] = "mf:other"
	for d: Dictionary in p2["download_urls"]:
		d["url"] = str(d["url"]).replace("/mf/", "/mf2/")
	Downloads.enqueue_package(p2)
	Downloads.pause_group("mf:other")
	eq(Downloads.summarize(Downloads.group_jobs("mf:other"))["paused"], 3, "multi: pause group")
	Downloads.resume_group("mf:other")
	eq(Downloads.summarize(Downloads.group_jobs("mf:other"))["active"], 3, "multi: resume group")
	Downloads.remove_group("mf:other")
	eq(Downloads.group_jobs("mf:other").size(), 0, "multi: remove group")
	Downloads.remove_group("mf:tavern")
	Downloads.autostart = true
	Downloads.job_finished.disconnect(on_finished)
	Downloads.transport_factory = old_factory
	Downloads.engine_options = old_opts


# ================================================================ follow-up: browser-only downloads (Cloudflare 403)

func test_browser_only_downloads() -> void:
	check(MarketDlProto.is_browser_only(403, {"server": "cloudflare", "content-type": "text/html; charset=UTF-8"}), "browser-only: cloudflare 403")
	check(MarketDlProto.is_browser_only(429, {"cf-mitigated": "challenge"}), "browser-only: 429 challenge")
	check(not MarketDlProto.is_browser_only(429, {"retry-after": "3"}), "browser-only: plain 429 stays retryable")
	check(not MarketDlProto.is_browser_only(404, {"content-type": "text/html"}), "browser-only: 404 is not")
	# the exact answer sounds.tabletopaudio.com gave the app's real User-Agent (one live HEAD, 2026-12-09)
	var live_headers := MarketDlProto.lower_headers({"Content-Type": "text/html; charset=UTF-8", "Server": "cloudflare", "CF-RAY": "a676da86cfafb685-OTP",
		"Cache-Control": "private, max-age=0, no-store, no-cache, must-revalidate, post-check=0, pre-check=0"})
	check(MarketDlProto.is_browser_only(403, live_headers), "browser-only: live Tabletop Audio answer is detected")
	Downloads.forget_browser_hosts()
	eq([Downloads.matches_expected("536_Battle_Cleric.mp3", "536_Battle_Cleric.mp3"), Downloads.matches_expected("536_Battle_Cleric (1).mp3", "536_Battle_Cleric.mp3"),
		Downloads.matches_expected("536_Battle_Cleric-2.mp3", "536_Battle_Cleric.mp3"), Downloads.matches_expected("536_Battle_Clerics.mp3", "536_Battle_Cleric.mp3"),
		Downloads.matches_expected("536_Battle_Cleric.ogg", "536_Battle_Cleric.mp3")], [true, true, true, false, false], "browser-only: browser file names")
	# Tabletop Audio is flagged, older workspaces get the flag
	var tta := _default("tabletop-audio")
	check(bool(tta.get("download_via_browser", false)), "browser-only: tabletop audio flagged")
	var old_tta := tta.duplicate(true)
	old_tta.erase("download_via_browser")
	check(MarketSources.upgrade_builtin(old_tta) and bool(old_tta["download_via_browser"]), "browser-only: flag added to older copies")
	var tp: Dictionary = MarketAdapters.parse(tta, TTA)["packages"][0]
	check(bool(tp["download_via_browser"]), "browser-only: flag on the packages")

	var server := FakeServer.new()
	var data := make_data(3000, 5)
	var u_cf := "https://sounds.example/536_Battle_Cleric.mp3"
	server.routes[u_cf] = func(_r: Dictionary) -> Dictionary: return {"code": 403, "headers": {"server": "cloudflare", "content-type": "text/html"}, "body": "<html>Just a moment…</html>".to_utf8_buffer()}
	var old_factory: Callable = Downloads.transport_factory
	var old_opts: Dictionary = Downloads.engine_options
	var old_open: Callable = Downloads.open_url
	var opened: Array = []
	Downloads.transport_factory = func() -> Variant: return FakeTransport.new(server)
	Downloads.engine_options = {"backoff_base_ms": 5, "max_attempts": 2}
	Downloads.open_url = func(u: String) -> void: opened.append(u)
	var inbox := _tmp.path_join("fake_downloads")
	Store.remove_recursive(inbox)
	Store.ensure_dir(inbox)
	Store.write_text(inbox.path_join("old.txt"), "x")
	Downloads.browser_watch_dirs = PackedStringArray([inbox])
	# automatic fallback: an ordinary source answered by Cloudflare
	var pkg := MarketPkg.make("snd", "cleric")
	pkg["title"] = "Battle Cleric"
	pkg["license"] = MarketPkg.license("CC BY-NC-ND 4.0", "", "", "“Battle Cleric” by Tabletop Audio – CC BY-NC-ND 4.0")
	pkg["download_urls"] = [MarketPkg.download(u_cf)]
	var ids: PackedStringArray = Downloads.enqueue_package(pkg, [], true)
	check(await _wait_for(func() -> bool: return Downloads.get_job(ids[0]).get("state") == "browser", 5.0), "browser-only: 403 html turns into a browser download (%s)" % Downloads.get_job(ids[0]).get("state"))
	eq(opened, [u_cf], "browser-only: url opened in the browser once")
	eq(server.hits(u_cf), 1, "browser-only: no retries against the protection")
	eq(Downloads.active_count(), 1, "browser-only: waiting job counts as active")
	check(MarketDownloadsPanel.status_text(Downloads.get_job(ids[0])).begins_with("Waiting for the browser download"), "browser-only: status text")
	# the browser saves the file (as a duplicate name) -> imported with provenance, installed
	Store.write_bytes(inbox.path_join("536_Battle_Cleric (1).mp3"), data)
	for i in 4:
		Downloads._browser_poll()
	var j: Dictionary = Downloads.get_job(ids[0])
	eq(j["state"], "done", "browser-only: file picked up from the Downloads folder")
	eq(str(j["dest"]).get_file(), "536_Battle_Cleric (1).mp3", "browser-only: dest is the browser file")
	check(Downloads.is_installed("snd:cleric") and Downloads.installed_files("snd:cleric").has("536_battle_cleric.mp3"), "browser-only: package marked installed")
	check(str(j["provenance"]["attribution"]).contains("Tabletop Audio"), "browser-only: provenance kept for the import")
	check(Downloads.took_browser_file(inbox.path_join("536_Battle_Cleric (1).mp3")), "browser-only: the market watcher can tell the file was taken")
	# the refusing host is remembered: an unflagged package of it goes to the browser without a request
	check(Downloads.is_browser_only_url("https://sounds.example/other.mp3") and Downloads.browser_hosts().has("sounds.example"), "browser-only: host remembered")
	var pkg_same := MarketPkg.make("snd", "druid")
	pkg_same["download_urls"] = [MarketPkg.download("https://sounds.example/537_Druid.mp3")]
	check(Downloads.needs_browser(pkg_same), "browser-only: needs_browser for a known host")
	var hits_same := server.log.size()
	var id_same: String = Downloads.enqueue_package(pkg_same, [], true)[0]
	eq([Downloads.get_job(id_same)["state"], server.log.size() - hits_same], ["browser", 0], "browser-only: known host goes straight to the browser")
	Downloads.cancel(id_same)
	Downloads.remove(id_same)
	# remembered in the queue file, forgotten after BROWSER_HOST_DAYS
	Downloads._save_now()
	var qf: Variant = Store.read_json(App.ws("market", "downloads.json"), {})
	check(qf is Dictionary and (qf.get("browser_hosts", {}) as Dictionary).has("sounds.example"), "browser-only: host persisted")
	(Downloads.get("_browser_hosts") as Dictionary)["old.example"] = Time.get_unix_time_from_system() - (Downloads.BROWSER_HOST_DAYS + 1) * 86400.0
	check(not Downloads.is_browser_only_url("https://old.example/a.mp3"), "browser-only: remembered hosts expire")
	# a multi-file package on a protected host: the first refusal sends the queued siblings to the
	# browser without further requests (at most MAX_PER_HOST requests were in flight)
	var cf_files := ["a.mp3", "b.mp3", "c.mp3", "d.mp3"]
	var cf_pkg := MarketPkg.make("cfm", "pack")
	cf_pkg["title"] = "Protected pack"
	cf_pkg["download_urls"] = []
	for f: String in cf_files:
		var fu := "https://cf.example/" + f
		server.routes[fu] = func(_r: Dictionary) -> Dictionary: return {"code": 403, "headers": {"server": "cloudflare", "content-type": "text/html"}, "body": "<html>Attention Required</html>".to_utf8_buffer()}
		(cf_pkg["download_urls"] as Array).append(MarketPkg.download(fu))
	opened.clear()
	var cf_hits := server.log.size()
	var cf_ids: PackedStringArray = Downloads.enqueue_package(cf_pkg, [], true)
	check(await _wait_for(func() -> bool:
		for cid in cf_ids:
			if Downloads.get_job(cid).get("state") != "browser":
				return false
		return true, 5.0), "browser-only: every file of the protected package waits for the browser")
	check(server.log.size() - cf_hits <= Downloads.MAX_PER_HOST, "browser-only: no request per file against the protection (%d)" % (server.log.size() - cf_hits))
	eq(opened.size(), cf_files.size(), "browser-only: each file opened once in the browser")
	Downloads.cancel_group("cfm:pack")
	Downloads.remove_group("cfm:pack")
	# flagged source whose host refused the probe lately (wave 6: one probe per week): no network
	# request at all, cancel stops waiting
	var hits_before := server.log.size()
	opened.clear()
	var p2 := tp.duplicate(true)
	Downloads.set_probe(MarketDlProto.host_of(str((MarketPkg.files(p2)[0] as Dictionary)["url"])), false)
	var id2: String = Downloads.enqueue_package(p2, [], true)[0]
	eq(Downloads.get_job(id2)["state"], "browser", "browser-only: flagged package goes to the browser directly")
	eq([opened.size(), server.log.size() - hits_before], [1, 0], "browser-only: opened, nothing requested in-app")
	Downloads.cancel(id2)
	eq(Downloads.get_job(id2)["state"], "canceled", "browser-only: cancel")
	Downloads.retry(id2)
	eq([Downloads.get_job(id2)["state"], opened.size()], ["browser", 2], "browser-only: retry opens the browser again")
	Downloads.remove(id2)
	Downloads.remove(ids[0])
	# audio preview: a refused probe turns into browser_only (no broken player), the host is
	# remembered and later previews do not knock again
	var prev := MarketAudioPreview.new()
	add_child(prev)
	prev.make_transport = func() -> Variant: return FakeTransport.new(server)
	MarketListing.offline = false
	var u_prev := "https://preview.example/536_Battle_Cleric.mp3"
	server.routes[u_prev] = func(_r: Dictionary) -> Dictionary: return {"code": 403, "headers": {"server": "cloudflare", "content-type": "text/html"}, "body": "<html>Just a moment…</html>".to_utf8_buffer()}
	prev.play(u_prev)
	check(await _wait_for(func() -> bool: return prev.state == "error", 5.0), "preview: refused probe ends (%s)" % prev.state)
	check(prev.browser_only and Downloads.is_browser_only_url(u_prev), "preview: browser-only detected and remembered")
	var hits_prev := server.hits(u_prev)
	prev.play(u_prev)
	eq([prev.state, prev.browser_only, server.hits(u_prev)], ["error", true, hits_prev], "preview: known host is not requested again")
	MarketListing.offline = true
	prev.queue_free()
	Downloads.forget_browser_hosts()
	Downloads.browser_watch_dirs = PackedStringArray()
	Downloads.open_url = old_open
	Downloads.transport_factory = old_factory
	Downloads.engine_options = old_opts


## Market view: flagged packages / packages of a host that refused the app show the browser
## hand-off (button, notice, "Listen in browser", card line) instead of a broken player.
func test_browser_view() -> void:
	var path := ProjectSettings.globalize_path("res://market/examples/dmc_index.example.json")
	var fixture := MarketSources.normalize({"id": "fixture", "name": "Fixture-Index", "type": "dmc_index", "url": path})
	MarketSources.save_all([fixture])
	Downloads.forget_browser_hosts()
	var view: Control = (load("res://market/market_view.gd") as GDScript).new()
	view.size = Vector2(1500, 900)
	get_tree().root.add_child(view)
	check(await _wait_for(func() -> bool: return (view.get("_cards") as Dictionary).has("fixture:tavern-ambience"), 5.0), "browser view: fixture loaded")
	var cards: Dictionary = view.get("_cards")
	if not cards.has("fixture:tavern-ambience"):
		view.queue_free()
		return
	var card: MarketCard = cards["fixture:tavern-ambience"]
	var tavern: Dictionary = card.pkg
	view.call("_select_package", tavern)
	await get_tree().process_frame
	var dl_btn: Button = view.get("_dl_btn")
	check(dl_btn != null and dl_btn.text.begins_with("Download & import"), "browser view: normal download button first")
	check(view.get("_play_btn") != null, "browser view: in-app preview while the host is not known")
	check(not card.get("_browser_hint").visible, "browser view: no browser line on the card yet")
	# the host refuses the app (download or preview probe) -> everything switches to the browser
	var host_url := str((MarketPkg.direct_downloads(tavern)[0] as Dictionary)["url"])
	Downloads.note_browser_host(host_url)
	await get_tree().process_frame
	dl_btn = view.get("_dl_btn")
	check(dl_btn != null and dl_btn.text.begins_with("Download via browser"), "browser view: download button hands off to the browser (%s)" % (dl_btn.text if dl_btn != null else "null"))
	check(view.get("_play_btn") == null, "browser view: no in-app player for a refusing host")
	var texts := PackedStringArray()
	for n in (view.get("_detail_body") as Control).find_children("*", "", true, false):
		if n is Button:
			texts.append((n as Button).text)
		elif n is Label:
			texts.append((n as Label).text)
	check(texts.has("Listen in browser"), "browser view: “Listen in browser” offered")
	var notice := false
	for t in texts:
		if t.begins_with("This website only allows downloads in a browser"):
			notice = true
	check(notice, "browser view: the detail pane explains why")
	check(card.get("_browser_hint").visible and card.tooltip_text.contains("only allows downloads in a browser"), "browser view: card line + tooltip")
	Downloads.forget_browser_hosts()
	view.queue_free()
	await get_tree().process_frame


## Regression (review): exporting the credits of a fresh workspace named the starter collection "Torch".
func test_credits_starter_library() -> void:
	await _wait_for(func() -> bool: return Library.is_loaded() and not Library.is_busy(), 10.0)
	var starter := Library.query({"collection": "starter"})
	if starter.size() < 2:
		print("market_test: starter content not present – starter credits check skipped")
		return
	var path := _tmp.path_join("credits_starter.md")
	MarketCredits.export_to(path)
	var md := FileAccess.get_file_as_string(path)
	var col_name := ""
	for c: Dictionary in Library.collections():
		if c["id"] == "starter":
			col_name = str(c["name"])
	check(md.contains("**%s**" % col_name), "credits: starter collection credited by its collection name")
	for it: Dictionary in starter:
		if md.contains("**%s** by" % str(it["name"])):
			check(false, "credits: starter group titled after the item %s" % it["name"])
			break
