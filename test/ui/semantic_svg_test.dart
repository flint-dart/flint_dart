import 'package:flint_dart/flint_ui_server.dart';
import 'package:test/test.dart';

void main() {
  group('Semantic HTML primitives', () {
    test('render semantic landmark tags with styles and children', () {
      final page = Main(
        dartStyle: const DartStyle(display: Display.flex),
        children: [
          Header(child: Nav(child: Link(href: '/', child: Text('Home')))),
          Article(child: Text('Post')),
          Aside(child: Text('Sidebar')),
          Footer(child: Text('Copyright')),
        ],
      );

      final html = const FlintServerRenderer().render(page);
      expect(html, contains('<main'));
      expect(html, contains('<header'));
      expect(html, contains('<nav'));
      expect(html, contains('<article'));
      expect(html, contains('<aside'));
      expect(html, contains('<footer'));
    });
  });

  group('Svg and SvgPath', () {
    test('render inline svg with attributes and path children', () {
      final icon = Svg(
        width: 24,
        height: 24,
        viewBox: '0 0 24 24',
        fill: 'none',
        stroke: 'currentColor',
        strokeWidth: 2,
        ariaHidden: true,
        children: [
          SvgPath(
            d: 'M5 12h14',
            strokeLinecap: 'round',
            strokeLinejoin: 'round',
          ),
          SvgGroup(
            transform: 'translate(2, 2)',
            children: [
              SvgCircle(cx: 10, cy: 10, r: 4, fill: 'currentColor'),
              SvgRect(width: 8, height: 6, rx: 2),
              SvgLine(x1: 0, y1: 0, x2: 12, y2: 12),
            ],
          ),
        ],
      );

      final html = const FlintServerRenderer().render(icon);
      expect(html, contains('<svg'));
      expect(html, contains('xmlns="http://www.w3.org/2000/svg"'));
      expect(html, contains('viewBox="0 0 24 24"'));
      expect(html, contains('aria-hidden="true"'));
      expect(html, contains('<path'));
      expect(html, contains('d="M5 12h14"'));
      expect(html, contains('stroke-linecap="round"'));
      expect(html, contains('<g transform="translate(2, 2)"'));
      expect(html, contains('<circle cx="10" cy="10" r="4"'));
      expect(html, contains('<rect x="0" y="0" width="8" height="6" rx="2"'));
      expect(html, contains('<line x1="0" y1="0" x2="12" y2="12"'));
    });
  });
}
