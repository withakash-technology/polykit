"""The shapes of the Polykit logo and its lettering. Every part is wound clockwise, so overlaps unite."""
from math import cos, sin, radians, hypot, tan, acos
n = lambda v: f"{v:.2f}".rstrip("0").rstrip(".")
def rect(x, y, w, h): return f"M{n(x)} {n(y)}H{n(x+w)}V{n(y+h)}H{n(x)}Z"
def circle(cx, cy, r): return f"M{n(cx-r)} {n(cy)}A{n(r)} {n(r)} 0 1 1 {n(cx+r)} {n(cy)}A{n(r)} {n(r)} 0 1 1 {n(cx-r)} {n(cy)}Z"
def hole(cx, cy, r): return f"M{n(cx-r)} {n(cy)}A{n(r)} {n(r)} 0 1 0 {n(cx+r)} {n(cy)}A{n(r)} {n(r)} 0 1 0 {n(cx-r)} {n(cy)}Z"
def rrect(x, y, w, h, tl, tr=None, br=None, bl=None):
    tr, br, bl = (tl if v is None else v for v in (tr, br, bl))
    a = lambda r, X, Y: f"A{n(r)} {n(r)} 0 0 1 {n(X)} {n(Y)}" if r else ""
    return (f"M{n(x+tl)} {n(y)}H{n(x+w-tr)}{a(tr,x+w,y+tr)}V{n(y+h-br)}{a(br,x+w-br,y+h)}H{n(x+bl)}{a(bl,x,y+h-bl)}V{n(y+tl)}{a(tl,x+tl,y)}Z")
def arc(cx, cy, ro, ri, a0, a1):
    """Band between two radii. 0° is right, 90° is down."""
    p = lambda r, a: f"{n(cx+r*cos(radians(a)))} {n(cy+r*sin(radians(a)))}"
    big = int(a1 - a0 > 180)
    return f"M{p(ro,a0)}A{n(ro)} {n(ro)} 0 {big} 1 {p(ro,a1)}L{p(ri,a1)}A{n(ri)} {n(ri)} 0 {big} 0 {p(ri,a0)}Z"

def poly(points, radius=0):
    """Clockwise polygon. `radius` rounds every corner with a true arc; a number per corner also works."""
    k = len(points); rs = radius if isinstance(radius, list) else [radius]*k; d = ""
    for i, (x, y) in enumerate(points):
        (ax, ay), (bx, by) = points[i-1], points[(i+1) % k]
        u = ((ax-x)/hypot(ax-x, ay-y), (ay-y)/hypot(ax-x, ay-y)); v = ((bx-x)/hypot(bx-x, by-y), (by-y)/hypot(bx-x, by-y))
        r = rs[i]
        if r:
            t = r / tan(acos(u[0]*v[0]+u[1]*v[1])/2)
            turn = int(u[0]*v[1]-u[1]*v[0] < 0)
            d += f"{'L' if d else 'M'}{n(x+u[0]*t)} {n(y+u[1]*t)}A{n(r)} {n(r)} 0 0 {turn} {n(x+v[0]*t)} {n(y+v[1]*t)}"
        else:
            d += f"{'L' if d else 'M'}{n(x)} {n(y)}"
    return d + "Z"

def tool():
    # Four tools opened like a fan, 30 degrees apart, around one pivot. Each has its own tip.
    px, py, w, L = 52, 204, 38, 188; out = []
    def turned(pts, a): return [(px+x*cos(radians(a))-y*sin(radians(a)), py+x*sin(radians(a))+y*cos(radians(a))) for x, y in pts]
    h = w/2
    tips = [[(24,-h),(L,-h),(L,h),(24,h)], [(24,-h),(L-h*1.2,-h),(L+2,0),(L-h*1.2,h),(24,h)], [(24,-h),(L,-h),(L,h),(24,h)], [(24,-h),(L,-h),(L-w,h),(24,h)]]
    rad = [[0,h-.01,h-.01,0],[0,4,4,4,0],[0,5,5,0],[0,5,5,0]]
    for a, p, r in zip((-90,-60,-30,0), tips, rad): out.append(poly(turned(p, a), r))
    return out + [circle(px, py, 32), hole(px, py, 13)]

def word(x, B=170):
    W, X, R = 26, 98, 45; r, T = R-W, B-98; out = []
    o = lambda x: circle(x+50,B-49,50) + hole(x+50,B-49,24)
    def P(x): return [rect(x,T,W,X+44), o(x)], 100
    def O(x): return [o(x)], 100
    def l(x): return [rect(x,T-50,W,X+50)], W
    def y(x): return [rect(x,T,W,X-R), arc(x+R,B-R,R,r,0,180), rect(x+2*R-W,T,W,X), arc(x+R,B,R,r,0,90), rect(x+R-20,B+R-W,20.5,W)], 2*R
    def k(x): return [rect(x,T-50,W,X+50), poly([(x+56,T),(x+90,T),(x+44,B-38),(x+10,B-38)]), poly([(x+24,T+44),(x+55,T+44),(x+93,B),(x+61,B)])], 93
    def i(x): return [rect(x,T,W,X), circle(x+W/2,T-31,17)], W
    def t(x): return [rect(x+16,T-32,W,X+32-R), arc(x+16+R,B-R,R,r,90,180), rect(x+15.5+R,B-W,12,W), rect(x,T,76,24)], 76
    for f, gap in ((P,14),(O,18),(l,18),(y,22),(k,12),(i,14),(t,0)):
        d, w = f(x); out += d; x += w + gap
    return out, x
