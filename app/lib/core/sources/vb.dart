import 'dart:convert';

import 'package:html/dom.dart' as dom;

import '../model.dart';
import '../native.dart';
import '../sites.dart';
import '../source.dart';
import '../util.dart';

/// 影片頁的讚好表單：送到哪、整個表單的欄位、目前是否已讚好
class VbLike {
  final String action;
  final List<(String, String)> fields;
  final bool liked;
  const VbLike(this.action, this.fields, this.liked);
}

/// vb：網站沒有 API，全部從 HTML 解析（有 Cloudflare，走隱藏 WebView）。影片是直連 MP4（多畫質），要帶 Referer。
class VbSource extends Source {
  VbSource() : super('vb');

  /// 類型名稱要跟網站的查詢參數完全一致（Base64 存放）
  static final List<String> genres = b64('6KOP55WqLOazoem6teeVqixNb3Rpb24gQW5pbWUsM0RDRywyLjVELDJE5YuV55WrLEFJ55Sf5oiQLE1NRCxDb3NwbGF5').split(',');
  static const sorts = ['最新上市', '最新上傳', '本日排行', '本週排行', '本月排行', '觀看次數', '讚好比例'];

  @override
  List<Section> get sections => [
        const Section('home', '首頁', shelves: true),
        Section('browse', '分類', filters: [
          FilterSpec('genre', '類型', [('', '全部'), for (final g in genres) (g, g)]),
          FilterSpec('sort', '排序', [for (final s in sorts) (s, s)]),
        ]),
        const Section('subs', '訂閱內容'),
        const Section('likes', '讚好的影片'),
        const Section('saves', '稍後觀看'),
      ];

  @override
  bool get hasAccount => true;

  /// 帳號自己的頁面在 /user/<帳號編號>/…（讚好的影片 likes、稍後觀看 saves…）。
  /// 編號從 /subscriptions 頁面上的「個人中心」連結讀，記在記憶體；被轉到登入頁時清掉（換帳號登入後重讀）。
  /// 以前的 /playlists 現在不論有沒有登入都回 HTTP 500（2026-11-30 實測）。
  String _userId = '';

  Future<String> userPath(String sub) async {
    if (_userId.isEmpty) {
      final r = await Http.fetch(key, '/subscriptions');
      if (isLoginPage(r.url, r.text)) throw LoginError(key, '還沒登入 ${Sites.label(key)}');
      if (!r.ok) throw NetError(Http.errorText(r), r.status);
      _userId = RegExp(r'/user/(\d+)').firstMatch(r.text)?.group(1) ?? '';
      if (_userId.isEmpty) throw NetError('找不到帳號編號（網站可能改版）');
    }
    return '/user/$_userId/$sub';
  }

  /// 要登入的頁面：沒登入網站會轉到 /login
  Future<PageResult> accountList(String path, int page) async {
    final r = await Http.fetch(key, '$path${path.contains('?') ? '&' : '?'}page=$page');
    if (isLoginPage(r.url, r.text)) {
      _userId = '';
      throw LoginError(key, '還沒登入 ${Sites.label(key)}');
    }
    if (!r.ok) throw NetError(Http.errorText(r), r.status);
    final d = parseHtml(r.text);
    final items = parseCards(d.querySelectorAll('a[href*="watch?v="]'));
    return PageResult(items, items.isNotEmpty && d.querySelector('a[href*="page=${page + 1}"]') != null);
  }

  /// 被轉到登入頁（網址是 /login，或頁面上是登入表單）
  static bool isLoginPage(String url, String html) =>
      RegExp(r'/login(?:[/?#]|$)').hasMatch(url) || RegExp(r'<form[^>]+action="[^"]*/login"[\s\S]{0,3000}name="password"').hasMatch(html);

  /// 「收藏」頁的網站收藏 = 讚好的影片
  @override
  Future<PageResult> favorites(int page) async => accountList(await userPath('likes'), page);

  @override
  List<FilterSpec> get searchFilters => [
        FilterSpec('genre', '類型', [('', '全部'), for (final g in genres) (g, g)]),
        FilterSpec('sort', '排序', [('', '預設'), for (final s in sorts) (s, s)]),
      ];

  String searchUrl({String query = '', String genre = '', String sort = ''}) {
    final p = [
      if (query.trim().isNotEmpty) 'query=${enc(query.trim())}',
      if (genre.isNotEmpty) 'genre=${enc(genre)}',
      if (sort.isNotEmpty) 'sort=${enc(sort)}',
    ];
    return '$base/search${p.isEmpty ? '' : '?${p.join('&')}'}';
  }

  Future<dom.Document> _doc(String url) async => parseHtml(await Http.text(key, url));

  @override
  Future<List<Shelf>> shelves(String section) async {
    final d = await _doc('/');
    final out = <Shelf>[];
    for (final header in d.querySelectorAll('a.horizontal-row-title')) {
      final h3 = header.querySelector('h3');
      final title = (h3?.nodes.whereType<dom.Text>().map((t) => t.text).join() ?? '').trim();
      // 標題後面到下一個標題之間的影片都屬於這一列
      final links = <dom.Element>[];
      var n = header.nextElementSibling;
      while (n != null && !(n.localName == 'a' && n.classes.contains('horizontal-row-title'))) {
        links.addAll(n.querySelectorAll('a[href*="watch?v="]'));
        n = n.nextElementSibling;
      }
      final items = parseCards(links);
      if (title.isEmpty || items.isEmpty) continue;
      out.add(Shelf(title, items, more: Link(key, title, {'section': 'browse', 'url': abs(header.attributes['href'], base)})));
    }
    return out;
  }

  @override
  Future<PageResult> list(Map<String, String> params, int page) async {
    final section = params['section'];
    if (section == 'subs') return accountList('/subscriptions', page);
    if (section == 'saves') return accountList(await userPath('saves'), page);
    // lists：舊版的「我的清單」（以前存下來的頁面可能還是這個）
    if (section == 'likes' || section == 'lists' || section == 'fav') return accountList(await userPath('likes'), page);
    final url = params['url'] ?? searchUrl(genre: params['genre'] ?? '', sort: params['sort'] ?? sorts.first);
    return _list(url, page);
  }

  Future<PageResult> _list(String url, int page) async {
    final d = await _doc('$url${url.contains('?') ? '&' : '?'}page=$page');
    final items = parseCards(d.querySelectorAll('a[href*="watch?v="]'));
    return PageResult(items, items.isNotEmpty && d.querySelector('a[href*="page=${page + 1}"]') != null);
  }

  @override
  Future<PageResult> search(String q, int page, Map<String, String> params) =>
      _list(searchUrl(query: q, genre: params['genre'] ?? '', sort: params['sort'] ?? ''), page);

  @override
  Future<Detail> detail(Item item) async {
    final d = await _doc('/watch?v=${item.id}');
    final sources = <int, String>{};
    for (final s in d.querySelectorAll('video source')) {
      // 網站延遲載入時真正的網址放在 data-src，src 可能是空的或佔位用的
      final lazy = (s.attributes['data-src'] ?? '').trim();
      final src = abs(lazy.isNotEmpty ? lazy : s.attributes['src'], base);
      final q = int.tryParse(s.attributes['size'] ?? '') ?? int.tryParse(RegExp(r'(\d+)p').firstMatch(src)?.group(1) ?? '');
      if (q != null && src.isNotEmpty) sources.putIfAbsent(q, () => src);
    }
    final qualities = sources.keys.toList()..sort((a, b) => b.compareTo(a));
    final tags = <Link>[];
    for (final a in d.querySelectorAll('.single-video-tag a[href]')) {
      final name = a.nodes.whereType<dom.Text>().map((t) => t.text).join().replaceAll(' ', ' ').trim().replaceFirst(RegExp(r'^#'), '').trim();
      if (name.isEmpty || name == 'add' || name == 'remove') continue;
      tags.add(Link(key, name, {'section': 'browse', 'url': abs(a.attributes['href'], base)}));
    }
    final infoText = d.querySelectorAll('.video-description-panel .hidden-xs').map((e) => e.text.trim()).firstWhere((t) => t.contains('觀看次數'), orElse: () => '');
    final artist = d.querySelector('#video-artist-name').txt;
    final title = d.querySelector('#shareBtn-title').txt;
    final poster = abs(d.querySelector('video[poster]')?.attributes['poster'], base);
    final docTitle = d.querySelector('title').txt.split(' - ').first.trim();
    return Detail(
      item: item,
      title: title.isNotEmpty ? title : (docTitle.isNotEmpty ? docTitle : item.title),
      cover: poster.isNotEmpty ? poster : item.cover,
      description: d.querySelector('.video-caption-text')?.text.trim() ?? '',
      info: [
        if (artist.isNotEmpty) InfoRow('作者', artist, [Link(key, artist, {'section': 'browse', 'url': searchUrl(query: artist)})]),
        if (infoText.isNotEmpty) InfoRow('資訊', infoText),
        if (qualities.isNotEmpty) InfoRow('畫質', qualities.map((q) => '${q}p').join(' / ')),
      ],
      tags: tags,
      episodes: parseCards(d.querySelectorAll('#playlist-scroll a[href*="watch?v="]')),
      episodesTitle: '播放清單',
      related: parseCards(d.querySelectorAll('#related-tabcontent a[href*="watch?v="]')),
      url: '$base/watch?v=${item.id}',
      extra: {
        'sources': [for (final q in qualities) ('${q}p', sources[q]!)],
        'like': likeForm(d),
      },
    );
  }

  /// 影片頁的讚好表單（form#video-like-form）：網站收藏 = 讚好的影片。
  /// 沒登入時沒有表單或 like-user-id 是空的 → null。like-status 是 1 代表已讚好。
  VbLike? likeForm(dom.Document d) {
    final f = d.querySelector('form#video-like-form');
    if (f == null || (f.querySelector('[name="like-user-id"]')?.attributes['value'] ?? '').isEmpty) return null;
    final action = abs(f.attributes['action'], base);
    return VbLike(
      action.isNotEmpty ? action : '$base/like',
      [for (final i in f.querySelectorAll('input[name]')) (i.attributes['name']!, i.attributes['value'] ?? '')],
      f.querySelector('[name="like-status"]')?.attributes['value'] == '1',
    );
  }

  /// 加到／移出網站收藏（讚好）。網站的讚好按鈕是切換：照網站自己的程式送出整個表單、like-is-positive=1，
  /// 已讚好的再送一次就是取消。回傳新的狀態，並把 d.extra['like'] 換成網站回傳的新表單（下次切換要用新的狀態和計數）。
  Future<bool> setLiked(Detail d, bool on) async {
    final lf = d.extra['like'] as VbLike?;
    if (lf == null) throw LoginError(key, '還沒登入 ${Sites.label(key)}，登入後才能加到網站收藏');
    if (lf.liked == on) return on;
    final fields = [for (final f in lf.fields) (f.$1, f.$1 == 'like-is-positive' ? '1' : f.$2)];
    final token = fields.firstWhere((f) => f.$1 == '_token', orElse: () => ('', '')).$2;
    final r = await Http.fetch(key, lf.action, method: 'POST', body: Http.form(fields), web: true, headers: {
      'Accept': 'application/json',
      'X-Requested-With': 'XMLHttpRequest',
      'X-CSRF-TOKEN': token,
    });
    // 419：頁面放太久，表單的 token 過期了
    if (r.status == 419) throw NetError('頁面放太久了，請重新整理後再試');
    if (r.status == 401 || isLoginPage(r.url, r.text)) throw LoginError(key, '還沒登入 ${Sites.label(key)}，登入後才能加到網站收藏');
    if (!r.ok) throw NetError(Http.errorText(r), r.status);
    VbLike? next;
    try {
      final j = jsonDecode(r.text) as Map;
      next = likeForm(parseHtml('${j['likeBtn'] ?? ''}'));
    } catch (_) {}
    if (next == null) throw NetError('網站回應的格式看不懂（網站可能改版）');
    d.extra['like'] = next;
    return next.liked;
  }

  @override
  Future<Stream> stream(Detail d, {Item? episode}) async {
    final det = episode != null ? await detail(episode) : d;
    final q = (det.extra['sources'] as List?)?.cast<(String, String)>() ?? const [];
    if (q.isEmpty) throw NetError('找不到播放網址（網站可能改版）');
    return Stream('mp4', q.first.$2, qualities: q, headers: {'Referer': '$base/'});
  }

  /// 把一堆指向 watch?v= 的連結整理成影片卡片（同一部的縮圖連結和標題連結會合併）
  List<Item> parseCards(List<dom.Element> links) {
    final out = <String, Item>{};
    for (final a in links) {
      final href = a.attributes['href'] ?? '';
      final i = href.indexOf('watch?v=');
      if (i < 0) continue;
      final id = RegExp(r'^[A-Za-z0-9]+').firstMatch(href.substring(i + 8))?.group(0) ?? '';
      if (id.isEmpty) continue;
      final prev = out[id];
      // 往上找包住這張卡片的容器（裡面有標題），最多 4 層
      dom.Element card = a;
      var p = a.parent;
      for (var n = 0; n < 4 && p != null; n++, p = p.parent) {
        if (p.classes.contains('video-item-container') || p.querySelector('.video-title, .title, .home-rows-videos-title') != null) {
          card = p;
          break;
        }
      }
      final img = a.querySelector('img') ?? card.querySelector('img');
      final cover = abs(img?.attributes['src'], base);
      var title = a.querySelector('.title, .home-rows-videos-title').txt;
      if (title.isEmpty) title = card.querySelector('.video-title, .title, .home-rows-videos-title').txt;
      if (title.isEmpty) title = (card.attributes['title'] ?? a.attributes['title'] ?? '').trim();
      final duration = (a.querySelector('.duration') ?? card.querySelector('.duration')).txt;
      out[id] = Item(
        src: key,
        id: id,
        title: title.isNotEmpty ? title : (prev?.title ?? ''),
        cover: cover.isNotEmpty ? cover : (prev?.cover ?? ''),
        sub: duration.isNotEmpty ? duration : (prev?.sub ?? ''),
        poster: cover.contains('/cover/') || (prev?.poster ?? false),
      );
    }
    // 廣告或沒有封面的雜訊連結就不要了
    return out.values.where((v) => v.cover.isNotEmpty || v.title.isNotEmpty).toList();
  }
}
