package io.github.iamwilmar.mhriseport;
public class CheckMetrics {
 static final long NS=1000000000L;
 static String[] add(Metrics m,int sec,int fps){
  long[] a=new long[7+fps]; a[0]=(sec+1L)*NS;a[1]=fps;a[2]=fps*15000000L;a[3]=fps;
  a[4]=-1;a[5]=3200;a[6]=630;
  for(int j=0;j<fps;j++) a[7+j]=sec*NS+(j+1)*NS/fps;
  String line=m.row("V7.2",a,sec*2000L,8,",,,,");
  String[] v=(line+",42").split(",",-1);
  assert v.length==Metrics.HEADER.split(",").length;
  assert v[7].isEmpty() && v[16].isEmpty();
  return v;
 }
 public static void main(String[]args){
  Metrics m=new Metrics();m.resetTime(NS,0);
  String[] v=null;
  for(int sec=1;sec<=600;sec++)v=add(m,sec,45);
  assert v[18].equals("45.000") && v[8].equals("67.500") && v[6].equals("25.000");
  assert Math.abs(Double.parseDouble(v[19])-45)<.1;
  for(int sec=601;sec<=629;sec++)v=add(m,sec,30);
  assert v[21].isEmpty();
  v=add(m,630,30);assert v[21].equals("600.000");
  for(int sec=631;sec<=1200;sec++)v=add(m,sec,30);
  assert v[20].equals("30.000") && v[18].equals("37.500");
  v=add(m,1201,0);assert v[9].isEmpty()&&v[8].isEmpty()&&v[4].equals("0.000");
  System.out.println("PASS 1201 samples");
 }
}
