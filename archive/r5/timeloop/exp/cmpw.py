# max node difference between two waveform files, on the common grid; else interpolate
import sys,numpy as np
def rd(p):
    L=open(p).read().split("\n")[1:]; return np.array([[float(x) for x in l.split()] for l in L if l.strip()])
def cmp(a,b):
    if a.shape==b.shape and np.allclose(a[:,0],b[:,0],rtol=1e-9,atol=1e-21):
        d=np.abs(a[:,1:]-b[:,1:]); tol=1e-3*np.maximum(np.abs(a[:,1:]),np.abs(b[:,1:]))+1e-6
        return "same grid; max |dv| %.3g V, max dv/tol %.3g"%(d.max(),(d/tol).max())
    m=0
    for k in range(1,a.shape[1]): m=max(m,np.abs(np.interp(a[:,0],b[:,0],b[:,k])-a[:,k]).max())
    return "grids %d vs %d; max |dv| (interp) %.3g V"%(len(a),len(b),m)
if __name__=="__main__":
    print(cmp(rd(sys.argv[1]),rd(sys.argv[2])))
