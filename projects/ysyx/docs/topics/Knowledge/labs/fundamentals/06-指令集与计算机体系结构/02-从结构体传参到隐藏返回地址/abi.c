struct small { int x,y; };
struct big { int x,y,z; };
struct small two(int a, int b) {
  return (struct small){a+1,b+2};
}
struct big three(int a, int b) {
  return (struct big){a,b,a+b};
}
int sum10(int a,int b,int c,int d,int e,int f,int g,int h,int i,int j){
  return a+b+c+d+e+f+g+h+i+j;
}
