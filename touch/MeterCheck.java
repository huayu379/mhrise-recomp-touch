package io.github.iamwilmar.mhriseport;
public class MeterCheck {
 public static void main(String[] args){
  int na=Integer.MIN_VALUE;
  PowerSample p=new PowerSample(333,4,1500,0,na,na);
  assert p.mw==6000 && p.temp==333;
  assert new PowerSample(333,4000,-1500000,0,na,na).mw==6000;
  assert new PowerSample(333,4,1500,1,na,na).mw==-2;
  assert new PowerSample(333,4,1500,0,3950000,-2000000).mw==7900;
  assert new PowerSample(na,na,na,-1,na,na).mw==-1;
 }
}
