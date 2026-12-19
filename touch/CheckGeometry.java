class CheckGeometry {
 public static void main(String[] args) {
    float w=1920,h=881;
    float ring=ShortcutGeometry.radius(h,24,h,0.6999999284744263f);
    float dx=0.2982684075832367f*w,dy=0.8499999642372131f*h,pad=.13f*h;
    System.out.println(ShortcutGeometry.encode(w,h,16f/9,0.7112554311752319f*w,0.574999988079071f*h,ring,dx,dy,pad));
    System.out.println(ShortcutGeometry.encode(w,h,16f/9,1150,340,ring,dx,dy,pad));
    System.out.println(ShortcutGeometry.encode(w,h,16f/9,1150,340,ring,dx,dy,pad*1.35f));
    System.out.println(ShortcutGeometry.encode(w,h,16f/9,1333,411,ShortcutGeometry.radius(h,24,h,.84f),440,520,pad*.8f));
    System.out.println(ShortcutGeometry.encode(2400,1080,20f/9,1600,550,259.2f,550,830,140.4f));
    System.out.println(ShortcutGeometry.encode(1600,1200,16f/9,900,430,216,400,850,117));
    assert ShortcutGeometry.radius(1000,40,1600,2.5f)==400;
    assert ShortcutGeometry.radius(1000,15,600,.5f)==100;
 }
}